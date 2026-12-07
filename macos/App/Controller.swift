// Single owner of the connection request, renewal and recovery in the logged-in user session.
import AppKit
import Network
import SystemConfiguration

/// The connection as the menu bar icon shows it. A person needs nothing finer at a glance.
enum Connection: String {
    /// No connection requested.
    case off
    /// Requested and on the way: checking the network, signing in, starting or rebuilding the tunnel.
    case connecting
    /// Recovery is pending. Auto KVPN keeps trying without requiring a user action.
    case waiting
    /// Requested, and only the person can fix what stops it. The menu offers the fix.
    case actionRequired = "needs-you"
    case connected

    var title: String {
        switch self {
        case .off: return "Off"
        case .connecting: return "Connecting"
        case .waiting: return "Waiting"
        case .actionRequired: return "Action required"
        case .connected: return "Connected"
        }
    }
}

/// Consent applies only to the verified transport and connection request the user saw.
struct RenewalContext: Equatable {
    let generation: Int
    let transport: Int
}

final class Controller {
    private struct Renewal {
        let id = UUID()
        let startedAt: Date
        var evidence: RenewalEvidence
        var neededAction = false
        var replacementStarted = false
    }

    var settings: AccountSettings
    private(set) var connection = Connection.off
    /// What happens now, or what is wrong, in one sentence.
    private(set) var message = "Disconnected."
    /// What stops or holds the requested connection. Its fix is the one button the menu offers.
    private(set) var problem: Problem?
    /// The last check of the network, internet and KVPN server links.
    private(set) var path: PathReport?
    /// When the last path report arrived. A report is trusted for ten seconds after it arrived, however long
    /// its probes took, so a slow network cannot make every report stale on arrival.
    private var pathArrived = Date.distantPast
    /// True only after the helper confirms that the requested stop and cleanup have finished.
    private(set) var disconnectConfirmed = false
    /// The helper's last reply. Nil until it first answers.
    private(set) var helper: HelperReply?
    /// The helper's last status, while its last reply was one.
    var helperStatus: HelperStatus? { helper?.status }
    /// OpenConnect runs, including while it is being stopped.
    private var transportRunning: Bool { helperStatus?.transport.id != nil }
    /// The network hook has configured the running tunnel.
    private var tunnelConfigured: Bool {
        if case .connected? = helperStatus?.transport { return true }
        return false
    }
    /// OpenConnect is closing, its session is being logged out, or the routes of a closed transport are still
    /// being removed.
    private var transportStopping: Bool {
        switch helperStatus?.transport {
        case .stopping?, .loggingOut?: return true
        case .stopped?: if case .cleanupPending? = helperStatus?.network { return true } else { return false }
        default: return false
        }
    }
    /// No transport, no logout and no cleanup left.
    private var transportStopped: Bool { helperStatus?.transport == .stopped && !transportStopping }
    /// The helper holds a session cookie that has not expired, so the transport can resume without a sign-in.
    private var sessionAvailable: Bool {
        if case .held? = helperStatus?.session { return true }
        return false
    }
    private(set) var statistics = Statistics()
    /// Identifies the current manual code prompt, including through updates to its guidance.
    private(set) var codePrompt: UUID?
    var awaitingCode: Bool { codePrompt != nil }
    /// The current verified sign-in is waiting for replacement consent until this deadline.
    private(set) var confirmationExpiresAt: Date?
    private var authenticationExpiresAt: Date?
    private static let authenticationTimeout: TimeInterval = 300
    private var smsRequested = false
    /// Why Messages could not supply this attempt's code, from the worker's last code event.
    private var codeUnreadable: SMSReason?
    /// A paused sign-in: its problem and the sentence shown, which may add what was kept, such as the tunnel.
    private struct PausedSignIn {
        let problem: Problem
        let sentence: String
    }
    /// Retains the required action across sleep and network changes until an explicit retry.
    private var authenticationFailure: PausedSignIn? {
        didSet { if authenticationFailure == nil { renewalCredentialWarning = false } }
    }
    /// The failure is a warning that the saved password cannot be read for the coming renewal, raised while
    /// the session still works. Like a renewal waiting for credentials, it is not an outage.
    private var renewalCredentialWarning = false
    private(set) var activity: [String] = []
    private var activityTracker = ActivityTracker()
    private let recordActivity: ((ActivityChange) -> Void)?
    private(set) var nextAttempt: Date?
    private(set) var comparingRoutes = false
    private(set) var comparisonMessage: String?
    var changed: (() -> Void)?

    private var policy = RecoveryPolicy()
    private let authentication: AuthenticationSession
    private let save: (AccountSettings) throws -> Void
    private let password: (String) throws -> String
    /// Retained only for the requested connection. Renewal never reopens Keychain after a successful read.
    private var connectionPassword: String?
    private let now: () -> Date
    private let helperRequest: ((HelperRequest, @escaping (HelperReply) -> Void) -> Void)?
    private let checkPath: (@escaping (PathReport) -> Void) -> Void
    private let invalidatePathCheck: () -> Void
    private let probeKAIST: ([String], String, @escaping (Double?) -> Void) -> Void
    private let compareRouteDelays: (String, String, String, @escaping (Double?, Double?) -> Void) -> Void
    private let observesSystem: Bool
    private let scheduleRetry: ((TimeInterval, @escaping () -> Void) -> Timer)?
    private let monitor = NWPathMonitor()
    private let worker = DispatchQueue(label: "local.auto-kvpn.controller")
    private let networkStore = SCDynamicStoreCreate(nil, "Auto KVPN network observer" as CFString, nil, nil)
    /// Nil until macOS reports its first path. A known offline path overrides cached helper status.
    private var online: Bool?
    private var networkSignature = ""
    private var sleeping = false
    private var helperRequests = 0
    private var checking = false
    private var authenticating = false
    /// Set when only the person can continue: automatic attempts stop until Retry Now, Connect or a fix.
    private var blocked = false
    private var stopNeedsSaving = false
    private var saveFailure: String?
    /// An account change or renewal must discard the helper's cookie before any new sign-in.
    private var clearingSession = false
    private var renewal: Renewal?
    /// Raised when an intent, account or network changes. Earlier asynchronous replies are discarded.
    private var generation = 0
    /// At least one successful probe belongs to this tunnel. Consecutive failures separately revoke health.
    private var kaistAnswered = false
    private var kaistFailures = 0
    /// One unanswered check can be a single lost reply. It is repeated soon and changes nothing on its own.
    /// Two in a row mean KAIST is silent through the tunnel.
    private var kaistSilent: Bool { kaistFailures >= 2 }
    private static let kaistRecheckDelay: TimeInterval = 10
    private var kaistRecheck: Timer?
    /// Consecutive status requests the helper did not answer in time. A heavily loaded Mac can delay one
    /// reply, so the earlier status stands until this many in a row go unanswered.
    private var unansweredStatus = 0
    private static let unansweredStatusLimit = 3
    private var heartbeat: Timer?
    private var probeTimer: Timer?
    private var probing = false
    private var measuring = false
    private var probeGeneration = 0
    /// The transport the current probes measure. A new transport restarts them.
    private var measuredTunnel: TransportID?
    private var retry: Timer?
    private var deadline: Timer?
    private var wakeObservers: [NSObjectProtocol] = []

    /// A menu action tied to an old account, network or connection request must not act on its replacement.
    var actionGeneration: Int { generation }

    /// The session's expiry, from the lifetime KAIST reported at sign-in. A working session is never ended
    /// early: renewal begins once this time has passed and the transport has closed.
    var renewsAt: Date? {
        helperStatus?.session.times?.expiresAt
    }

    /// A working, current session can be renewed when the person asks. Reconciliation renews a session that
    /// KAIST ended at expiry.
    var renewalContext: RenewalContext? {
        guard settings.desired, !sleeping, !blocked, !authenticating, !clearingSession, renewal == nil,
              connection == .connected, sessionAvailable, renewsAt != nil else { return nil }
        return RenewalContext(generation: generation, transport: probeGeneration)
    }

    init(settings: AccountSettings = AccountSettings.load(),
         authentication: AuthenticationSession = Authentication(),
         save: @escaping (AccountSettings) throws -> Void = { try $0.save() },
         password: @escaping (String) throws -> String = { try passwordForAccount($0) },
         now: @escaping () -> Date = Date.init,
         observesSystem: Bool = true,
         scheduleRetry: ((TimeInterval, @escaping () -> Void) -> Timer)? = nil,
         helperRequest: ((HelperRequest, @escaping (HelperReply) -> Void) -> Void)? = nil,
         checkPath: ((@escaping (PathReport) -> Void) -> Void)? = nil,
         probeKAIST: (([String], String, @escaping (Double?) -> Void) -> Void)? = nil,
         compareRouteDelays: ((String, String, String, @escaping (Double?, Double?) -> Void) -> Void)? = nil,
         recordActivity: ((ActivityChange) -> Void)? = nil) {
        self.settings = settings
        self.authentication = authentication
        self.save = save
        self.password = password
        self.now = now
        self.recordActivity = recordActivity
        statistics = Statistics(startedAt: now())
        self.observesSystem = observesSystem
        self.scheduleRetry = scheduleRetry ?? (observesSystem ? { interval, action in
            Self.scheduleTimer(interval: interval, repeats: false) { _ in action() }
        } : nil)
        self.helperRequest = helperRequest
        let checker = PathChecker()
        self.invalidatePathCheck = checker.invalidate
        self.checkPath = checkPath ?? { checker.check(completion: $0) }
        self.probeKAIST = probeKAIST ?? { servers, interface, completion in
            DispatchQueue.global().async {
                let time = Probe.dnsRoundTrip(servers: servers, interface: interface, timeout: 5)
                DispatchQueue.main.async { completion(time) }
            }
        }
        self.compareRouteDelays = compareRouteDelays ?? { server, tunnel, physical, completion in
            DispatchQueue.global().async {
                let result = Probe.compareRoutes(server: server, tunnel: tunnel, physical: physical)
                DispatchQueue.main.async { completion(result.viaVPN, result.direct) }
            }
        }
        guard observesSystem else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                let primary = self.networkStore.flatMap { SCDynamicStoreCopyValue($0, "State:/Network/Global/IPv4" as CFString) as? [String: Any] } ?? [:]
                let interface = primary["PrimaryInterface"] as? String ?? ""
                let router = primary["Router"] as? String ?? ""
                let addresses = self.networkStore.flatMap { SCDynamicStoreCopyValue($0, "State:/Network/Interface/\(interface)/IPv4" as CFString) as? [String: Any] } ?? [:]
                let signature = "\(path.status):\(interface):\(router):\(addresses["Addresses"] ?? "")"
                guard self.networkSignature != signature else { return }
                self.networkSignature = signature
                self.networkChanged(path.status == .satisfied)
            }
        }
        monitor.start(queue: worker)
        let notifications = NSWorkspace.shared.notificationCenter
        wakeObservers.append(notifications.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.setSleeping(true)
        })
        wakeObservers.append(notifications.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setSleeping(false)
        })
        heartbeat = Self.scheduleTimer(interval: 10, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
    }

    var isAwake: Bool { !sleeping }

    /// Disconnect is offered whenever something may still run or still needs to be stopped.
    var needsDisconnect: Bool {
        settings.desired || !disconnectConfirmed || stopNeedsSaving || transportRunning ||
            helperStatus?.network.failure != nil
    }

    /// The state of each path link: true works, false broken, missing when not known.
    var links: [PathLink: Bool] {
        var result: [PathLink: Bool] = [:]
        if let path {
            result[.network] = path.network?.address != nil
            if let internet = path.internet {
                if case .reachable = internet { result[.internet] = true } else { result[.internet] = false }
            }
            if let server = path.server { result[.server] = server != .unreachable }
        }
        if tunnelConfigured, online != false, !sleeping {
            result[.signIn] = true
            result[.tunnel] = true
            if kaistSilent { result[.kaist] = false } else if kaistAnswered { result[.kaist] = true }
        }
        if let problem, confirmationExpiresAt == nil { result[problem.link] = false }
        return result
    }

    // MARK: Requests from the menu and the command

    func handle(_ body: [String: Any]) -> [String: Any] {
        guard body.count == 1, let operation = body["operation"] as? String else { return ["error": "Invalid request."] }
        switch operation {
        case "connect":
            connect()
            if !settings.desired { return ["error": message] }
        case "disconnect":
            disconnect()
            if stopNeedsSaving { return ["error": "The tunnel is stopping, but the saved connection choice could not be updated. " + (saveFailure ?? "Check Settings.")] }
        case "status": break
        case "activity": return ["activity": activity]
        default: return ["error": "Unsupported operation."]
        }
        return status()
    }

    func connect() {
        if settings.desired && !blocked { refresh(); return }
        settings.desired = true
        disconnectConfirmed = false
        blocked = false
        authenticationFailure = nil
        do { try save(settings); stopNeedsSaving = false }
        catch {
            settings.desired = false
            show(.actionRequired, settings.loadFailure?.sentence ?? "Could not save the connection request. Free disk space and choose Connect again.")
            return
        }
        path = nil
        refresh()
    }

    func disconnect() {
        settings.desired = false
        connectionPassword = nil
        disconnectConfirmed = false
        clearingSession = false
        endRenewal()
        do { try save(settings); stopNeedsSaving = false }
        catch { stopNeedsSaving = true; saveFailure = error.localizedDescription }
        invalidateWork()
        blocked = false
        authenticationFailure = nil
        retry?.invalidate()
        deadline?.invalidate()
        nextAttempt = nil
        show(.off, "Disconnecting.")
        callHelper(.stop) { [weak self] result in
            guard let self else { return }
            self.helper = result
            if let problem = Self.helperProblem(result) { self.show(problem) } else { self.reconcile() }
        }
    }

    /// Continue this verified attempt. Consent is never carried into a later sign-in.
    func replaceOtherSession() {
        if settings.desired, !authenticating, problem?.fix == .restartReplacement {
            retryConnection()
            return
        }
        guard settings.desired, authenticating, problem?.fix == .replaceSession,
              let expiry = confirmationExpiresAt else { return }
        guard expiry > now() else { expireReplacement(); return }
        do {
            try authentication.confirmReplacement()
            confirmationExpiresAt = nil
            statistics.noteIntervention()
            show(.connecting, "Finishing the verified sign-in and replacing the other session. No new SMS is needed.")
        } catch {
            record(.signIn(.endedWithoutSession))
            invalidateWork()
            pauseAuthentication(.signIn(.endedWithoutSession), sentence: error.localizedDescription)
        }
    }

    /// Retry is not offered while another authentication step is pending.
    var retryAvailable: Bool {
        settings.desired && !authenticating && problem?.fix != .restartReplacement
            && [.waiting, .actionRequired].contains(connection)
    }

    func retryNow() {
        guard retryAvailable else { return }
        retryConnection()
    }

    func renewSession(_ context: RenewalContext) {
        guard renewalContext == context else { return }
        beginRenewal(.requested)
    }

    private func retryConnection() {
        statistics.noteIntervention()
        blocked = false
        authenticationFailure = nil
        retry?.invalidate()
        nextAttempt = nil
        path = nil
        policy.networkChanged()
        if helperStatus?.network.failure != nil {
            callHelper(sessionAvailable ? .resume : .stop) { [weak self] result in self?.helper = result; self?.schedule(2) }
        } else { refresh() }
    }

    func updateAccount(username: String, realm: String, savedPassword: String? = nil) throws {
        let differentAccount = settings.username != username || settings.realm != realm
        var updated = settings
        updated.username = username
        updated.realm = realm
        try save(updated)
        settings = updated
        connectionPassword = settings.desired ? savedPassword : nil
        if differentAccount {
            if let change = activityTracker.endRequest() { recordActivity?(change) }
            endRenewal()
            statistics.accountChanged()
        } else {
            // A Keychain warning for a working session clears without disturbing the tunnel or its checks.
            if renewalCredentialWarning {
                blocked = false
                authenticationFailure = nil
                refresh()
                return
            }
            // Repairing credentials continues the same request, including any incomplete renewal.
            if connection != .connected || renewal != nil { statistics.noteIntervention() }
            if connection == .connected && renewal == nil { changed?(); return }
        }
        invalidateWork()
        disconnectConfirmed = false
        blocked = false
        authenticationFailure = nil
        nextAttempt = nil
        guard differentAccount else { refresh(); return }
        clearingSession = true
        // Even a stopped transport can retain the previous account's cookie in the helper.
        callHelper(.stop) { [weak self] result in
            guard let self else { return }
            self.helper = result
            self.reconcile()
        }
    }

    func submitCode(_ code: String, for prompt: UUID) throws {
        guard codePrompt == prompt else { throw KVPNError.message("This verification prompt has ended.") }
        guard code.utf8.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) }) else {
            throw KVPNError.message("Enter the six digits from the current KAIST text.")
        }
        do { try authentication.submit(code: code) }
        catch {
            record(.signIn(.endedWithoutSession))
            invalidateWork()
            let sentence = "This sign-in can no longer accept a code. Choose Retry Now to request a new code."
            pauseAuthentication(.signIn(.endedWithoutSession), sentence: sentence)
            throw KVPNError.message(sentence)
        }
        codePrompt = nil
        statistics.noteIntervention()
        show(.connecting, "Verifying the SMS code.")
    }

    /// A person-requested comparison adds two small DNS requests, never a throughput test or a sign-in.
    func compareRoutes(completion: @escaping () -> Void) {
        guard !comparingRoutes else { completion(); return }
        guard connection == .connected, let server = helperStatus?.tunnel?.dns.first,
              let interface = helperStatus?.tunnel?.interface, let physical = path?.network?.interface else {
            comparisonMessage = "Connect before comparing the two routes."
            completion()
            return
        }
        let token = generation
        let transportToken = probeGeneration
        comparingRoutes = true
        comparisonMessage = nil
        compareRouteDelays(server, interface, physical) { [weak self] vpn, direct in
            defer { completion() }
            guard let self else { return }
            self.comparingRoutes = false
            guard token == self.generation else { return }
            guard transportToken == self.probeGeneration, self.connection == .connected,
                  self.helperStatus?.tunnel?.interface == interface else {
                self.comparisonMessage = "The connection changed. Compare again after it reconnects."
                return
            }
            self.statistics.recordComparison(RouteComparison(time: self.now(), destination: server, viaVPN: vpn, direct: direct))
        }
    }

    /// The machine-readable state for `auto-kvpn status --json`. Never contains a password, cookie or code.
    func status() -> [String: Any] {
        let iso = ISO8601DateFormatter()
        var tunnelStatus: [String: Any] = [:]
        if connection == .connected {
            tunnelStatus["interface"] = helperStatus?.tunnel?.interface ?? ""
            tunnelStatus["address"] = helperStatus?.tunnel?.address ?? ""
            tunnelStatus["routes"] = helperStatus?.tunnel?.routes.rawValue ?? ""
            if let since = statistics.connectedSince { tunnelStatus["connected_at"] = iso.string(from: since) }
            if let renewsAt { tunnelStatus["renews_at"] = iso.string(from: renewsAt) }
            if case .held(let times)? = helperStatus?.session {
                tunnelStatus["session_started_at"] = iso.string(from: times.startedAt)
            }
        }
        var path: [String: String] = [:]
        let known = links
        for link in PathLink.allCases { path[link.rawValue] = known[link].map { $0 ? "ok" : "broken" } ?? "unknown" }
        var measured: [String: Any] = ["interruptions_today": statistics.interruptionsToday,
                                       "longest_gap_today_seconds": Int(statistics.longestGapToday),
                                       "monitoring_since": iso.string(from: statistics.monitoringSince),
                                       "automatic_recoveries": statistics.automaticRecoveries,
                                       "recoveries_needing_attention": statistics.recoveriesNeedingAttention,
                                       "expiry_renewals": statistics.scheduledRenewals,
                                       "requested_renewals": statistics.requestedRenewals]
        if let recovery = statistics.lastRecovery {
            measured["last_recovery"] = ["completed_at": iso.string(from: recovery.completedAt),
                                         "seconds": recovery.seconds, "needed_attention": recovery.neededAttention]
        }
        if let first = statistics.firstConnectedAt { measured["first_connected_at"] = iso.string(from: first) }
        if let renewal = statistics.lastRenewalAt { measured["last_renewal_at"] = iso.string(from: renewal) }
        for (name, history) in [("vpn_check", statistics.kaist), ("network_check", statistics.internet)] {
            let summary = ProbeSummary(history, at: now())
            var value: [String: Any] = ["samples_last_hour": summary.samples.count, "answered_last_hour": summary.answered,
                                       "fresh": summary.isFresh, "interpretation": summary.interpretation]
            if let latest = summary.latest { value["checked_at"] = iso.string(from: latest.time) }
            if let median = summary.median { value["median_ms_last_hour"] = median }
            measured[name] = value
        }
        if let value = statistics.kaist.last?.milliseconds { measured["kaist_delay_ms"] = (value * 10).rounded() / 10 }
        if let value = statistics.internet.last?.milliseconds { measured["internet_delay_ms"] = (value * 10).rounded() / 10 }
        if connection == .connected, let interface = helperStatus?.tunnel?.interface,
           let traffic = Statistics.traffic(interface: interface) {
            measured["received_bytes"] = traffic.received
            measured["sent_bytes"] = traffic.sent
        }
        return ["version": applicationVersion, "requested": settings.desired, "connection": connection.rawValue,
                "build": ["app": applicationVersion, "helper": helperStatus?.build.version ?? "unknown",
                          "openconnect": helperStatus?.build.openConnect ?? "unknown"],
                "message": message, "fix": problem?.fix?.rawValue ?? NSNull(), "path": path,
                "tunnel": tunnelStatus, "statistics": measured]
    }

    // MARK: Reconciliation

    func refresh() {
        guard helperRequests == 0, !sleeping else { return }
        callHelper(.status) { [weak self] result in
            guard let self else { return }
            self.helper = result
            self.reconcile()
            // A paused sign-in may retain the same state without calling show(). A successful heartbeat
            // still observes it, so history should not invent a monitoring gap while the app is active.
            self.observeState()
        }
    }

    private func callHelper(_ request: HelperRequest, completion: @escaping (HelperReply) -> Void) {
        helperRequests += 1
        let token = generation
        let receive: (HelperReply) -> Void = { [weak self] result in
            guard let self else { return }
            self.helperRequests -= 1
            guard self.generation == token else { return }
            if result == .unanswered, request == .status {
                self.unansweredStatus += 1
                if self.unansweredStatus < Self.unansweredStatusLimit, let helper = self.helper, helper.status != nil {
                    self.note("The system helper did not answer a status request in time. Auto KVPN asks again.")
                    completion(helper)
                    return
                }
            } else { self.unansweredStatus = 0 }
            completion(result)
        }
        if let helperRequest { helperRequest(request, receive); return }
        worker.async {
            let result = askHelper(request)
            DispatchQueue.main.async { receive(result) }
        }
    }

    /// The problem a helper reply that is not a status poses. Nil for a status and before the first reply.
    private static func helperProblem(_ reply: HelperReply?) -> Problem? {
        switch reply {
        case nil, .status?: return nil
        case .unanswered?: return .helperUnanswered
        case .incompatible(let found)?: return .helperIncompatible(found: found)
        case .refused(let refusal)?: return .helperRefused(refusal)
        }
    }

    private func reconcile() {
        guard settings.desired else { reconcileStopped(); return }
        guard !sleeping else { return }
        if let problem = Self.helperProblem(helper) {
            stopProbes()
            record(problem)
            show(problem)
            return
        }
        let running = transportRunning
        let sessionAvailable = self.sessionAvailable
        if clearingSession {
            if let stop = helperStatus?.lastStop?.transport, var attempt = renewal, attempt.evidence.transportStop == nil {
                attempt.evidence.transportStop = stop
                renewal = attempt
                recordActivity?(.renewalEvidence(attempt.id, attempt.evidence))
            }
            if transportStopped, !sessionAvailable {
                clearingSession = false
                if let renewal {
                    recordRenewalMilestone(.previousSessionStopped)
                    let result = helperStatus?.lastStop?.logout ?? LogoutResult(.unconfirmed)
                    recordActivity?(.logout(renewal.id, result))
                    note(result.title + ".")
                }
            } else if helperStatus?.network.failure == nil {
                show(.connecting, "Closing the previous session before signing in.")
                if transportStopping { schedule(2) }
                else { stopSessionBeforeSignIn() }
                return
            }
        }
        if let condition = helperStatus?.network, let failure = condition.failure {
            stopProbes()
            record(.network(failure))
            if var attempt = renewal, !(attempt.evidence.networkFailures ?? []).contains(failure) {
                attempt.evidence.networkFailures = (attempt.evidence.networkFailures ?? []) + [failure]
                renewal = attempt
                recordActivity?(.renewalEvidence(attempt.id, attempt.evidence))
            }
            blocked = !failure.retryable
            show(.network(failure))
            guard failure.retryable else { return }
            // The helper owns cleanup retries, including after explicit Disconnect.
            if case .cleanupPending = condition { return }
            if nextAttempt == nil { schedule(policy.delayAfterFailure()); return }
            if let nextAttempt, nextAttempt > now() { return }
        }
        if online == false {
            stopProbes()
            record(.noNetwork)
            show(.noNetwork)
            return
        }
        if tunnelConfigured {
            let identity = helperStatus?.transport.id
            if measuredTunnel != identity { stopProbes(); measuredTunnel = identity }
        }
        // Past its expiry, a session whose transport has closed was ended by KAIST. Signing in again is its
        // renewal, without a logout. A credential warning raised for it becomes the renewal's own record.
        if renewal == nil, helperRequests == 0, !authenticating, !running, !sessionAvailable,
           !blocked || renewalCredentialWarning, let renewsAt, renewsAt <= now() {
            authenticationFailure = nil
            blocked = false
            beginRenewal(.scheduled)
        }
        if let failure = authenticationFailure {
            show(.actionRequired, failure.sentence, failure.problem)
            // A credential warning does not suspend health checks of the retained transport.
            if renewal?.replacementStarted == false || renewalCredentialWarning, tunnelConfigured { startProbes() }
            return
        }
        if transportStopping {
            show(.connecting, "Waiting for the old tunnel to close.")
            schedule(2)
            return
        }
        if renewal?.replacementStarted == false, !blocked {
            continueRenewal()
            // A requested renewal now closes the working session. One that KAIST ended signs in below.
            if clearingSession || renewal?.replacementStarted != true { return }
        }
        if tunnelConfigured {
            recordRenewalMilestone(.tunnelConfigured)
            if renewal == nil, connectionPassword == nil, !credentialsReadyForRenewal() {
                startProbes()
                return
            }
            if kaistAnswered && !kaistSilent {
                policy.networkChanged()
                var sentence = "Connected."
                if let renewsAt, renewsAt > now() {
                    sentence += " Renews at \(Self.clock.string(from: renewsAt))."
                } else if renewsAt != nil {
                    sentence += " Session expiry reached. Auto KVPN signs in again when KAIST closes it."
                }
                show(.connected, sentence)
            } else if kaistSilent {
                show(.kaistSilent)
            } else { show(.connecting, "Tunnel configured. Checking KAIST through it.") }
            startProbes()
            return
        }
        stopProbes()
        if running {
            if case .reconnecting? = helperStatus?.transport { show(.connecting, "VPN transport interrupted.") }
            else { show(.connecting, "Starting VPN transport.") }
            return
        }
        guard !authenticating, !blocked else { return }
        if let nextAttempt, nextAttempt > now() { return }
        // Check the way to the KVPN server first, so no code is requested while it cannot be reached.
        guard let path, now().timeIntervalSince(pathArrived) < 10 else { startPathCheck(); return }
        if let found = path.problem {
            record(found)
            show(found)
            schedule(found == .noNetwork ? 60 : policy.delayAfterFailure())
            return
        }
        if sessionAvailable {
            show(.connecting, "Restoring the existing VPN session.")
            callHelper(.resume) { [weak self] result in
                guard let self else { return }
                self.helper = result
                self.schedule(self.policy.delayAfterFailure())
            }
        } else { signIn() }
    }

    private func stopSessionBeforeSignIn() {
        guard helperRequests == 0 else { return }
        callHelper(.stop) { [weak self] result in
            guard let self else { return }
            self.helper = result
            self.schedule(2)
        }
    }

    private func beginRenewal(_ trigger: RenewalTrigger) {
        let commit = Bundle.main.object(forInfoDictionaryKey: "AutoKVPNCommit") as? String
        let build = commit.map { "\(applicationVersion) (\($0))" } ?? applicationVersion
        let evidence = RenewalEvidence(trigger: trigger, build: build)
        let attempt = Renewal(startedAt: now(), evidence: evidence)
        renewal = attempt
        recordActivity?(.add(ActivityEntry(id: attempt.id, startedAt: attempt.startedAt, cause: nil,
                                           outcome: .waiting, recoverySeconds: nil, renewalEvidence: evidence)))
        continueRenewal()
    }

    private func continueRenewal() {
        if let problem = credentialProblem() {
            record(problem)
            let retained = transportRunning ? " The current tunnel has been kept open."
                : sessionAvailable ? " The previous session has not been replaced." : ""
            pauseAuthentication(problem, sentence: problem.sentence + retained)
            return
        }
        recordRenewalMilestone(.credentialsReady)
        renewal?.replacementStarted = true
        if renewal?.neededAction == true { statistics.noteIntervention() }
        stopProbes()
        show(.connecting, "Renewing the KVPN session.")
        // Only a requested renewal replaces a working session, which is logged out first. A session KAIST
        // ended needs neither a stop nor a logout.
        guard transportRunning || sessionAvailable else { return }
        clearingSession = true
        stopSessionBeforeSignIn()
    }

    /// A session adopted from an earlier run of the app, such as after an upgrade, is renewed with the saved
    /// password, which this run has not read yet. Reading it now, without a dialog, raises a Keychain grant
    /// lost with a rebuild while the person is likely present, not at expiry. The working tunnel stays up.
    private func credentialsReadyForRenewal() -> Bool {
        guard let problem = credentialProblem() else { return true }
        pauseAuthentication(problem, sentence: problem.sentence + " The current tunnel has been kept open.", renewalWarning: true)
        return false
    }

    /// Why the saved account cannot be used without a dialog, or nil when its password was read.
    private func credentialProblem() -> Problem? {
        guard !settings.username.isEmpty else { return .noAccount }
        do {
            _ = try unattendedPassword()
            return nil
        } catch let error as CredentialAccessError {
            return .keychain(error.problem)
        } catch {
            return .keychain(.unreadable)
        }
    }

    private func endRenewal() {
        guard let renewal else { return }
        self.renewal = nil
        recordActivity?(.finish(renewal.id, .ended, nil))
    }

    private func reconcileStopped() {
        stopProbes()
        disconnectConfirmed = false
        if stopNeedsSaving {
            show(.actionRequired, "Disconnect could not be saved. " + (settings.loadFailure?.sentence ?? saveFailure ?? "Free disk space and choose Disconnect again."))
        } else if let condition = helperStatus?.network, let failure = condition.failure {
            var automatic = false
            if case .cleanupPending = condition { automatic = failure.retryable }
            show(automatic ? .waiting : .actionRequired, failure.sentence, .network(failure))
        } else if helperStatus == nil {
            let problem = Self.helperProblem(helper) ?? .helperUnanswered
            if case .helperIncompatible = problem {
                show(.actionRequired, "The app and system helper are incompatible, so shutdown cannot be confirmed. "
                     + "Run the installer to update both together.", problem)
            } else {
                show(.actionRequired, "The system helper does not answer, so it is not known whether the tunnel stopped.", problem)
            }
        } else if transportRunning || sessionAvailable {
            show(.off, "Disconnecting.")
            callHelper(.stop) { [weak self] result in
                guard let self else { return }
                self.helper = result
                // A running child is observed on the next heartbeat, without a recursive stop loop.
                if !self.transportRunning && !self.sessionAvailable { self.reconcileStopped() }
            }
        } else if transportStopped, !sessionAvailable {
            clearingSession = false
            if let failure = settings.loadFailure {
                show(.actionRequired, failure.sentence, failure)
                return
            }
            disconnectConfirmed = true
            show(.off, "Disconnected.")
        } else { show(.off, "Disconnecting.") }
    }

    private func startPathCheck() {
        guard !checking else { return }
        checking = true
        if connection != .waiting && connection != .actionRequired { show(.connecting, "Checking the network.") }
        let token = generation
        checkPath { [weak self] report in
            guard let self else { return }
            guard token == self.generation else { return }
            self.checking = false
            self.path = report
            self.pathArrived = self.now()
            self.reconcile()
        }
    }

    private func signIn() {
        let now = self.now()
        if let problem = credentialProblem() {
            record(problem)
            pauseAuthentication(problem)
            return
        }
        guard let password = connectionPassword else { return }
        do {
            smsRequested = false
            codeUnreadable = nil
            authenticating = true
            confirmationExpiresAt = nil
            let expiry = now.addingTimeInterval(Self.authenticationTimeout)
            authenticationExpiresAt = expiry
            recordRenewalMilestone(.signInStarted)
            show(.connecting, "Signing in to KAIST.")
            let token = generation
            try authentication.start(settings: settings, password: password, expiresAt: expiry) { [weak self] value in
                guard let self, self.generation == token else { return }
                self.authenticationEvent(value)
            }
            deadline?.invalidate()
            if observesSystem { deadline = Self.scheduleTimer(interval: Self.authenticationTimeout, repeats: false) { [weak self] _ in
                guard let self else { return }
                if self.confirmationExpiresAt != nil { self.expireReplacement(); return }
                // A code still awaited at the attempt's end was never received.
                let problem: Problem = self.smsRequested && self.codePrompt != nil
                    ? .signIn(.codeTimedOut(unreadable: self.codeUnreadable)) : .signIn(.timedOut)
                self.record(problem)
                self.invalidateWork()
                self.pauseAuthentication(problem)
            } }
        } catch {
            record(.signIn(.couldNotStart))
            invalidateWork()
            pauseAuthentication(.signIn(.couldNotStart))
        }
    }

    private func unattendedPassword() throws -> String {
        if let connectionPassword { return connectionPassword }
        let value = try password(settings.username)
        connectionPassword = value
        return value
    }

    private func authenticationEvent(_ value: [String: Any]) {
        guard settings.desired else { return }
        switch value["event"] as? String {
        case "sms-requested":
            smsRequested = true
            recordRenewalMilestone(.smsRequested)
        case "code":
            smsRequested = true
            recordRenewalMilestone(.smsRequested)
            codeUnreadable = (value["reason"] as? String).flatMap(SMSReason.init(rawValue:))
            if value["automatic"] as? Bool == true {
                codePrompt = nil
                show(.connecting, "Waiting for the KAIST text. You may need to confirm an existing session next.")
            } else {
                if codePrompt == nil { codePrompt = UUID() }
                let problem = Problem.signIn(.codeNeeded(unreadable: codeUnreadable))
                record(problem)
                show(problem)
            }
        case "replacement":
            guard authenticating, let expiry = value["expires_at"] as? Double, let authenticationExpiresAt else { return }
            codePrompt = nil
            confirmationExpiresAt = min(Date(timeIntervalSince1970: expiry), authenticationExpiresAt)
            record(.signIn(.consentNeeded))
            show(.signIn(.consentNeeded))
        case "session":
            deadline?.invalidate()
            confirmationExpiresAt = nil
            authenticationExpiresAt = nil
            codePrompt = nil
            authenticating = false
            guard let cookie = value["cookie"] as? String, validCookie(cookie),
                  let lifetime = value["lifetime"] as? Double, (1...36_000).contains(lifetime),
                  let authenticatedAt = value["authenticated_at"] as? Double,
                  authenticatedAt.isFinite, authenticatedAt > 0 else {
                record(.signIn(.invalidSession))
                pauseAuthentication(.signIn(.invalidSession))
                return
            }
            let remaining = lifetime - max(0, now().timeIntervalSince1970 - authenticatedAt)
            guard remaining >= 1 else {
                record(.sessionExpiredBeforeStart)
                pauseAuthentication(.sessionExpiredBeforeStart)
                return
            }
            recordRenewalMilestone(.sessionAccepted)
            show(.connecting, "Starting the tunnel.")
            guard let grant = SessionGrant(cookie: cookie, lifetime: remaining) else {
                record(.signIn(.invalidSession))
                pauseAuthentication(.signIn(.invalidSession))
                return
            }
            callHelper(.start(grant)) { [weak self] result in
                guard let self else { return }
                guard self.settings.desired else { return }
                self.helper = result
                if let problem = Self.helperProblem(result) {
                    self.record(problem)
                    self.blocked = true
                    self.show(problem)
                } else { self.schedule(2) }
            }
        case "error":
            let kind = value["kind"] as? String
            if kind == "account" { connectionPassword = nil }
            let failure = SignInFailure(workerError: value).afterSMS(smsRequested)
            guard failure != .consentExpired else { expireReplacement(); return }
            let problem = Problem.signIn(failure)
            record(problem)
            deadline?.invalidate()
            confirmationExpiresAt = nil
            authenticationExpiresAt = nil
            authenticating = false
            codePrompt = nil
            if problem.needsPerson { pauseAuthentication(problem); return }
            // The sign-in service stopped answering before a text was requested: check the path again first.
            path = nil
            show(problem)
            schedule(policy.delayAfterFailure())
        case "ended":
            deadline?.invalidate()
            if authenticating {
                record(.signIn(.endedWithoutSession))
                confirmationExpiresAt = nil
                authenticationExpiresAt = nil
                authenticating = false
                codePrompt = nil
                pauseAuthentication(.signIn(.endedWithoutSession))
            }
        default: break
        }
    }

    /// `sentence` replaces the problem's own when it adds what was kept, such as the working tunnel.
    private func pauseAuthentication(_ problem: Problem, sentence: String? = nil, renewalWarning: Bool = false) {
        let failure = PausedSignIn(problem: problem, sentence: sentence ?? problem.sentence)
        blocked = true
        authenticationFailure = failure
        renewalCredentialWarning = renewalWarning
        retry?.invalidate()
        nextAttempt = nil
        show(.actionRequired, failure.sentence, problem)
    }

    /// No confirmation was accepted, so the other session was left alone.
    private func expireReplacement() {
        record(.signIn(.consentExpired))
        invalidateWork()
        pauseAuthentication(.signIn(.consentExpired))
    }

    /// Cancels work tied to an old request, account or network. Helper effects already queued are
    /// ordered on the worker queue, but their replies must not update the new state.
    private func invalidateWork(pauseRequestedSMS: Bool = false) {
        if pauseRequestedSMS && authenticating {
            let problem: Problem = .signIn(confirmationExpiresAt == nil ? .interruptedAfterSMS : .consentInterrupted)
            record(problem)
            if confirmationExpiresAt != nil || smsRequested { pauseAuthentication(problem) }
        }
        smsRequested = false
        codeUnreadable = nil
        generation += 1
        // An old comparison finishes within its timeout. Keep it in flight to prevent overlap.
        comparisonMessage = nil
        checking = false
        path = nil
        authentication.cancel()
        authenticating = false
        confirmationExpiresAt = nil
        authenticationExpiresAt = nil
        codePrompt = nil
        deadline?.invalidate()
        stopProbes()
    }

    func setSleeping(_ asleep: Bool) {
        sleeping = asleep
        if asleep {
            invalidateWork(pauseRequestedSMS: true)
            retry?.invalidate()
            if settings.desired {
                show(.asleep)
            }
        } else { networkChanged(online ?? false) }
    }

    func networkChanged(_ available: Bool) {
        online = available
        invalidatePathCheck()
        invalidateWork(pauseRequestedSMS: true)
        guard settings.desired, !sleeping else { changed?(); return }
        retry?.invalidate()
        nextAttempt = nil
        policy.networkChanged()
        if !available {
            record(.noNetwork)
            show(.noNetwork)
        } else {
            // A running tunnel is rebuilt over the new network. Events come in bursts while a dock settles.
            if !clearingSession, renewsAt.map({ $0 > now() }) ?? true,
               transportRunning || sessionAvailable {
                show(.connecting, "Rebuilding the tunnel over the current network.")
                callHelper(.resume) { [weak self] result in self?.helper = result }
            }
            schedule(2)
        }
    }

    // MARK: Measurements while the tunnel is configured

    private func startProbes() {
        guard !probing else { return }
        probing = true
        measure()
        guard observesSystem, probing else { return }
        probeTimer = Self.scheduleTimer(interval: 60, repeats: true) { [weak self] _ in self?.measure() }
    }

    private func stopProbes() {
        probeGeneration += 1
        probing = false
        measuring = false
        kaistAnswered = false
        kaistFailures = 0
        measuredTunnel = nil
        probeTimer?.invalidate()
        probeTimer = nil
        kaistRecheck?.invalidate()
        kaistRecheck = nil
    }

    /// One bounded sample each to KAIST and to the physical network. One KAIST failure is checked again
    /// after ten seconds. Two consecutive failures rebuild the transport, including a tunnel that never
    /// answered. Probes never overlap.
    func measure() {
        guard probing, !measuring, online != false, !sleeping else { return }
        measuring = true
        let token = probeGeneration
        var remaining = 2
        let finish = { [weak self] in
            remaining -= 1
            if remaining == 0 { self?.measuring = false }
        }
        checkPath { [weak self] report in
            guard let self, token == self.probeGeneration else { return }
            finish()
            self.path = report
            self.pathArrived = self.now()
            if case .reachable(let time)? = report.internet { self.statistics.recordInternet(time, at: self.now()) }
            else { self.statistics.recordInternet(nil, at: self.now()) }
            self.changed?()
        }
        let servers = helperStatus?.tunnel?.dns ?? []
        let interface = helperStatus?.tunnel?.interface ?? ""
        probeKAIST(servers, interface) { [weak self] time in
            guard let self, token == self.probeGeneration else { return }
            finish()
            self.statistics.recordKAIST(time, at: self.now())
            if time != nil {
                self.kaistAnswered = true
                self.kaistFailures = 0
            } else {
                self.kaistFailures += 1
                if !self.kaistSilent, self.observesSystem {
                    self.kaistRecheck?.invalidate()
                    self.kaistRecheck = Self.scheduleTimer(interval: Self.kaistRecheckDelay, repeats: false) { [weak self] _ in
                        self?.measure()
                    }
                }
                if self.kaistSilent {
                    self.record(.kaistSilent)
                    // Past expiry the helper cannot restart the transport, so the rebuild only closes it and
                    // the renewal follows. The finding records the silence as the cause of this recovery
                    // before the probe state resets.
                    let sentence = "KAIST did not answer through the tunnel twice in a row. Rebuilding it."
                    self.show(.connecting, sentence, .kaistSilent)
                    self.stopProbes()
                    self.callHelper(.resume) { [weak self] result in
                        self?.helper = result
                        self?.schedule(2)
                    }
                    return
                }
            }
            self.reconcile()
        }
    }

    // MARK: State

    private func schedule(_ seconds: TimeInterval) {
        retry?.invalidate()
        nextAttempt = now().addingTimeInterval(seconds)
        retry = scheduleRetry?(seconds) { [weak self] in
            // Keep the elapsed deadline until reconciliation consumes it. Clearing it here
            // would make a persistent transient failure schedule its first retry again forever.
            self?.refresh()
        }
        changed?()
    }

    /// Show a problem with its own sentence: Action required when only the person can continue, else Waiting.
    private func show(_ problem: Problem) {
        show(problem.needsPerson ? .actionRequired : .waiting, problem.sentence, problem)
    }

    private func show(_ value: Connection, _ sentence: String, _ cause: Problem? = nil) {
        problem = cause
        if connection != value || message != sentence { note("\(value.title): \(sentence)") }
        connection = value
        message = sentence
        observeState()
        changed?()
    }

    /// Record the state after a transition or a heartbeat, including a sign-in paused for user action.
    private func observeState() {
        let at = now()
        // Credential readiness and tunnel health are independent until replacement starts.
        // Both history owners must receive the same observed connectivity and recovery cause.
        let checkingCredentials = renewal?.replacementStarted == false || renewalCredentialWarning
        let credentialWarning = checkingCredentials && problem?.link == .signIn && problem?.fix == .account
        let retainedTunnel = checkingCredentials && online != false && !sleeping
            && tunnelConfigured
            && kaistAnswered && !kaistSilent
        let connected = connection == .connected || retainedTunnel
        let recoveries = statistics.automaticRecoveries + statistics.recoveriesNeedingAttention
        // A routine manual SMS prompt and sleep are not problems on their own.
        var cause = awaitingCode || sleeping ? nil : problem?.activityCause
        if credentialWarning && !sleeping {
            // The renewal row records the credential warning. A concurrent connectivity failure
            // belongs to the transport, and may recover before account access is repaired.
            if online == false { cause = .network }
            else if kaistSilent { cause = .kaist }
            else if !tunnelConfigured { cause = .tunnel }
            else { cause = nil }
        }
        let assistedRenewal = renewal?.replacementStarted == true && renewal?.neededAction == true
        let recordsRecovery = renewal == nil || assistedRenewal || activityTracker.hasPendingProblem || cause != nil
        observeRenewal(at: at, connected: connection == .connected)
        statistics.update(connected: connected, requested: settings.desired, awake: !sleeping,
                          needsAttention: connection == .actionRequired && !credentialWarning,
                          recordsRecovery: recordsRecovery, at: at)
        let recovery = statistics.automaticRecoveries + statistics.recoveriesNeedingAttention > recoveries ? statistics.lastRecovery : nil
        let changes = activityTracker.observe(at: at, requested: settings.desired, awake: !sleeping, connected: connected,
            cause: cause, recovery: recovery)
        for change in changes { recordActivity?(change) }
    }

    private func observeRenewal(at time: Date, connected: Bool) {
        guard let renewal else { return }
        if connected && renewal.replacementStarted {
            self.renewal = nil
            statistics.recordRenewal(trigger: renewal.evidence.trigger, at: time)
            let outcome: ActivityOutcome = renewal.neededAction ? .renewedAfterAction : .renewed
            recordActivity?(.finish(renewal.id, outcome, max(0, time.timeIntervalSince(renewal.startedAt)), completedAt: time))
            return
        }
        if connection == .actionRequired && !renewal.neededAction {
            self.renewal?.neededAction = true
            recordActivity?(.renewalNeedsAction(renewal.id))
        }
    }

    private func recordRenewalMilestone(_ milestone: RenewalMilestone) {
        guard var attempt = renewal, attempt.evidence.note(milestone, at: now()) else { return }
        renewal = attempt
        recordActivity?(.renewalEvidence(attempt.id, attempt.evidence))
    }

    /// Note a problem in the current renewal's evidence, as its stored renewal issue.
    private func record(_ problem: Problem) {
        guard var attempt = renewal, attempt.evidence.note(problem.renewalIssue, at: now()) else { return }
        renewal = attempt
        recordActivity?(.renewalEvidence(attempt.id, attempt.evidence))
    }

    /// Connection work must continue during AppKit menu tracking and modal dialogs, not just idle UI time.
    static func scheduleTimer(interval: TimeInterval, repeats: Bool, action: @escaping (Timer) -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: repeats, block: action)
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    /// Add a fixed diagnostic message. Never include credentials or raw system output.
    func note(_ text: String) {
        // Bound both count and encoded size. Escapes and non-ASCII text count on the wire too.
        let line = "\(Self.timestamp.string(from: now())) \(String(decoding: text.utf8.prefix(2048), as: UTF8.self))"
        activity.append(line)
        while activity.count > 200 || ((try? JSONSerialization.data(withJSONObject: ["activity": activity]).count + 1) ?? (maximumMessage + 1)) > maximumMessage {
            activity.removeFirst()
        }
    }

    static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let timestamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}
