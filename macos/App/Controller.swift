// Runs the connection machine in the logged-in user session. Turns macOS callbacks, helper replies, sign-in
// worker messages and one timer into events, executes the machine's effects and publishes what it shows.
// It decides nothing: every decision is in Machine.handle (ConnectionMachine.swift).
import AppKit
import Network
import SystemConfiguration

final class Controller {
    /// The saved account and Connect choice. The runner writes it before telling the machine.
    private(set) var settings: AccountSettings
    private(set) var machine: Machine
    private(set) var statistics: Statistics
    /// Fixed diagnostic messages for `auto-kvpn activity`, newest last.
    private(set) var activity: [String] = []
    var changed: (() -> Void)?

    private var problems = ActivityTracker()
    private let recordActivity: ((ActivityChange) -> Void)?
    private var queue: [Event] = []
    private var handling = false
    private var timer: Timer?
    /// Read for the requested connection only. Renewal never reopens Keychain after a successful read (SGN-8).
    private var connectionPassword: String?
    /// Callers of `compareRoutes` waiting for the comparison in flight.
    private var comparisonDone: [() -> Void] = []

    private let authentication: AuthenticationSession
    private let save: (AccountSettings) throws -> Void
    private let password: (String) throws -> String
    private let now: () -> Date
    private let helperRequest: ((HelperRequest, @escaping (HelperReply) -> Void) -> Void)?
    private let checkPath: (@escaping (PathReport) -> Void) -> Void
    private let invalidatePathCheck: () -> Void
    private let probeKAIST: ([String], String, @escaping (Double?) -> Void) -> Void
    private let compareRouteDelays: (String, String, String, @escaping (Double?, Double?) -> Void) -> Void
    private let observesSystem: Bool
    private let monitor = NWPathMonitor()
    private let worker = DispatchQueue(label: "local.auto-kvpn.controller")
    private let networkStore = SCDynamicStoreCreate(nil, "Auto KVPN network observer" as CFString, nil, nil)
    /// One `networkChanged` per real change, because a dock produces bursts of path updates.
    private var networkSignature = ""
    private var wakeObservers: [NSObjectProtocol] = []

    /// Why Save of another account is refused while a sign-in waits for its SMS code (SGN-4, D4).
    static let accountChangeRefused = "A sign-in is waiting for its SMS code. Save the new account after it finishes, or choose Disconnect first."

    init(settings: AccountSettings = AccountSettings.load(),
         authentication: AuthenticationSession = Authentication(),
         save: @escaping (AccountSettings) throws -> Void = { try $0.save() },
         password: @escaping (String) throws -> String = { try passwordForAccount($0) },
         now: @escaping () -> Date = Date.init,
         observesSystem: Bool = true,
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
        self.observesSystem = observesSystem
        self.helperRequest = helperRequest
        let commit = Bundle.main.object(forInfoDictionaryKey: "AutoKVPNCommit") as? String
        machine = Machine(requested: settings.desired, account: Account(username: settings.username, realm: settings.realm),
                          settingsProblem: settings.loadFailure,
                          build: commit.map { "\(applicationVersion) (\($0))" } ?? applicationVersion, at: now())
        statistics = Statistics(startedAt: now())
        let checker = PathChecker()
        invalidatePathCheck = checker.invalidate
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
                // The first report after launch is the network as it is, not a change of it, so a working
                // tunnel is not rebuilt each time the app starts. Only a missing network is news then.
                let first = self.networkSignature.isEmpty
                self.networkSignature = signature
                if first && path.status == .satisfied { return }
                self.networkChanged(path.status == .satisfied)
            }
        }
        monitor.start(queue: worker)
        let notifications = NSWorkspace.shared.notificationCenter
        wakeObservers.append(notifications.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setSleeping(true)
        })
        wakeObservers.append(notifications.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.setSleeping(false)
        })
        send(.clock)
    }

    // MARK: Running the machine

    /// Events are handled one at a time, each to completion, in arrival order. An effect that answers at once,
    /// such as a test fake or a Keychain read, queues its event behind the current one.
    private func send(_ event: Event) {
        queue.append(event)
        guard !handling else { return }
        handling = true
        while !queue.isEmpty {
            let event = queue.removeFirst()
            let before = machine
            let time = now()
            let effects = machine.handle(event, at: time)
            observe(event, from: before, at: time)
            effects.forEach(execute)
        }
        handling = false
        rescheduleTimer()
        changed?()
    }

    /// One timer at the machine's next deadline: the status poll, a retry, a probe or a sign-in deadline.
    private func rescheduleTimer() {
        guard observesSystem else { return }
        timer?.invalidate()
        timer = nil
        guard let deadline = machine.nextDeadline else { return }
        timer = Self.scheduleTimer(interval: max(0, deadline.timeIntervalSince(now())), repeats: false) { [weak self] _ in
            self?.timerFired()
        }
    }

    private func execute(_ effect: Effect) {
        switch effect {
        case .sendHelper(let id, let request):
            callHelper(request) { [weak self] reply in self?.send(.helperReplied(id, reply)) }
        case .startSignIn(let id, let account, let deadline):
            var signInSettings = settings
            signInSettings.username = account.username
            signInSettings.realm = account.realm
            do {
                guard let password = connectionPassword else { throw KVPNError.message("No password in memory.") }
                try authentication.start(settings: signInSettings, password: password, expiresAt: deadline) { [weak self] value in
                    if value["event"] as? String == "ended" { self?.send(.workerEnded(id)); return }
                    guard let message = WorkerMessage(worker: value) else { return }
                    self?.send(.worker(id, message))
                }
            } catch { send(.worker(id, .failed(.couldNotStart))) }
        case .submitCode(let id, let code):
            do { try authentication.submit(code: code.digits) }
            catch { send(.worker(id, .failed(.endedWithoutSession))) }
        case .confirmReplacement(let id):
            do { try authentication.confirmReplacement() }
            catch { send(.worker(id, .failed(.endedWithoutSession))) }
        case .cancelSignIn:
            authentication.cancel()
        case .readPassword(let account):
            do {
                connectionPassword = try password(account.username)
                send(.passwordRead(.read))
            } catch let error as CredentialAccessError {
                send(.passwordRead(.failed(error.problem)))
            } catch {
                send(.passwordRead(.failed(.unreadable)))
            }
        case .forgetPassword:
            connectionPassword = nil
        case .checkPath(let id):
            checkPath { [weak self] report in self?.send(.pathReported(id, report)) }
        case .cancelPathChecks:
            invalidatePathCheck()
        case .probeKAIST(let id, let network):
            probeKAIST(network.dns, network.interface) { [weak self] time in self?.send(.kaistProbed(id, milliseconds: time)) }
        case .compareRoutes(let id, let destination, let tunnel, let physical):
            compareRouteDelays(destination, tunnel, physical) { [weak self] vpn, direct in
                guard let self else { return }
                send(.routesCompared(id, viaVPN: vpn, direct: direct))
                let waiting = comparisonDone
                comparisonDone = []
                waiting.forEach { $0() }
            }
        case .measure(let measurement):
            let time = now()
            switch measurement {
            case .kaist(let milliseconds): statistics.recordKAIST(milliseconds, at: time)
            case .internet(let milliseconds): statistics.recordInternet(milliseconds, at: time)
            case .comparison(let comparison): statistics.recordComparison(comparison)
            case .renewal(let trigger): statistics.recordRenewal(trigger: trigger, at: time)
            }
        case .record(let change):
            if case .logout(_, let result) = change { note(result.title + ".") }
            recordActivity?(change)
        }
    }

    private func callHelper(_ request: HelperRequest, completion: @escaping (HelperReply) -> Void) {
        let receive: (HelperReply) -> Void = { [weak self] reply in
            if reply == .unanswered, request == .status {
                self?.note("The system helper did not answer a status request in time. Auto KVPN asks again.")
            }
            completion(reply)
        }
        if let helperRequest { helperRequest(request, receive); return }
        worker.async {
            let reply = askHelper(request)
            DispatchQueue.main.async { receive(reply) }
        }
    }

    /// Feed live statistics and the Activity problem rows from one transition, and note a changed display.
    private func observe(_ event: Event, from before: Machine, at time: Date) {
        let shown = machine.display(at: time)
        if shown != before.display(at: time) { note("\(shown.connection.title): \(shown.sentence)") }
        // A person's action that the machine accepted counts as an intervention in the gap it ends.
        switch event {
        case .retryNow, .replaceOtherSession, .submitCode, .accountSaved, .keychainAccessAllowed:
            if machine.connection != before.connection { statistics.noteIntervention() }
        default:
            break
        }
        let requested: Bool
        if case .requested = machine.connection { requested = true } else { requested = false }
        let awake = machine.environment.awake
        // A renewal that completes in this transition still keeps its outage out of the recovery count.
        let renewal = renewalRecord(of: machine) ?? renewalRecord(of: before)
        // A routine manual SMS prompt and sleep are not problems on their own.
        let cause = machine.codePrompt(at: time) != nil || !awake ? nil : machine.requestedPhase?.problem?.activityCause
        let recordsRecovery = renewal == nil || renewal?.neededAction == true || problems.hasPendingProblem || cause != nil
        let recoveries = statistics.automaticRecoveries + statistics.recoveriesNeedingAttention
        statistics.update(connected: machine.tunnelUp, requested: requested, awake: awake,
                          needsAttention: shown.connection == .actionRequired, recordsRecovery: recordsRecovery, at: time)
        let recovery = statistics.automaticRecoveries + statistics.recoveriesNeedingAttention > recoveries ? statistics.lastRecovery : nil
        for change in problems.observe(at: time, requested: requested, awake: awake, connected: machine.tunnelUp,
                                       cause: cause, recovery: recovery) {
            recordActivity?(change)
        }
    }

    private func renewalRecord(of machine: Machine) -> RenewalRecord? {
        guard case .requested(let request) = machine.connection else { return nil }
        return request.renewal
    }

    // MARK: What the panel, the menu and the command read

    var display: Display { machine.display(at: now()) }
    var connection: Connection { display.connection }
    /// What happens now, or what is wrong, in one sentence.
    var message: String { display.sentence }
    /// What stops or holds the requested connection. Its fix is the one button the menu offers.
    var problem: Problem? { display.problem }
    /// The last check of the network, internet and KVPN server links.
    var path: PathReport? { machine.environment.lastPath }
    var helperStatus: HelperStatus? { machine.helper.status }
    var isAwake: Bool { machine.environment.awake }
    var codePrompt: WorkID<PromptWork>? { machine.codePrompt(at: now()) }
    var awaitingCode: Bool { codePrompt != nil }
    /// The current verified sign-in waits for replacement consent until this deadline.
    var confirmationExpiresAt: Date? { machine.consent?.deadline }
    /// The sign-in Replace Other Session continues, so the panel acts only on the one the person saw.
    var consentSignIn: WorkID<SignInWork>? { machine.consent?.signIn }
    var nextAttempt: Date? { machine.nextAttempt }
    var retryAvailable: Bool { machine.retryAvailable(at: now()) }
    var renewableSession: SessionTimes? { machine.renewableSession }
    var comparingRoutes: Bool { machine.comparison != nil }

    var comparisonMessage: String? {
        switch machine.comparisonNotice {
        case .notConnected?: return "Connect before comparing the two routes."
        case .connectionChanged?: return "The connection changed. Compare again after it reconnects."
        case nil: return nil
        }
    }

    /// The session's expiry, from the lifetime KAIST reported at sign-in. A working session is never ended
    /// early: renewal begins once this time has passed and the transport has closed.
    var renewsAt: Date? { helperStatus?.session.times?.expiresAt }

    /// True only after the helper confirms that the requested stop and cleanup have finished.
    var disconnectConfirmed: Bool {
        if case .off = machine.connection { return true }
        return false
    }

    /// Disconnect is offered whenever something may still run or still needs to be stopped.
    var needsDisconnect: Bool {
        guard disconnectConfirmed else { return true }
        return helperStatus?.transport.id != nil || helperStatus?.network.failure != nil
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
        if let tunnel = machine.tunnel, isAwake, machine.environment.network != .offline {
            result[.signIn] = true
            result[.tunnel] = true
            if tunnel.kaistAnswered { result[.kaist] = true }
        }
        if let problem, machine.consent == nil { result[problem.link] = false }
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
            if case .failed(let problem) = disconnect() {
                return ["error": "The tunnel is stopping, but the saved connection choice could not be updated. " + problem.sentence]
            }
        case "status": break
        case "activity": return ["activity": activity]
        default: return ["error": "Unsupported operation."]
        }
        return status()
    }

    /// Save Connect, then request the connection. A repeated Connect only retries what waits for the person.
    func connect() {
        guard !settings.desired else { send(.connect(.saved)); return }
        settings.desired = true
        do {
            try save(settings)
            send(.connect(.saved))
        } catch {
            settings.desired = false
            send(.connect(.failed(settings.loadFailure ?? .choiceNotSaved(.connect))))
        }
    }

    /// Save Disconnect, then stop. Stops even when the choice could not be saved, and returns whether it was.
    @discardableResult
    func disconnect() -> ChoiceSave {
        settings.desired = false
        connectionPassword = nil
        let saved: ChoiceSave
        do {
            try save(settings)
            saved = .saved
        } catch {
            saved = .failed(settings.loadFailure ?? .choiceNotSaved(.disconnect))
        }
        send(.disconnect(saved))
        return saved
    }

    /// Replace Other Session for the verified sign-in the person saw, or Sign In Again after its consent expired.
    func replaceOtherSession(for signIn: WorkID<SignInWork>? = nil) {
        if let consent = machine.consent {
            guard signIn == nil || signIn == consent.signIn else { return }
            send(.replaceOtherSession(consent.signIn))
        } else if problem?.fix == .restartReplacement {
            send(.retryNow)
        }
    }

    func retryNow() {
        guard retryAvailable else { return }
        send(.retryNow)
    }

    /// Renew Session… for the session the person saw (RNW-3).
    func renewSession(_ times: SessionTimes) {
        send(.renewSession(times))
    }

    /// Save in Account settings. Another account during an outstanding SMS request is refused (SGN-4, D4).
    func updateAccount(username: String, realm: String, savedPassword: String? = nil) throws {
        let account = Account(username: username, realm: realm)
        let differentAccount = account != machine.account
        if differentAccount, case .signingIn(let signIn)? = machine.requestedPhase, signIn.smsRequested {
            throw KVPNError.message(Self.accountChangeRefused)
        }
        var updated = settings
        updated.username = username
        updated.realm = realm
        try save(updated)
        settings = updated
        connectionPassword = settings.desired ? savedPassword ?? (differentAccount ? nil : connectionPassword) : nil
        if differentAccount {
            if let change = problems.endRequest() { recordActivity?(change) }
            statistics.accountChanged()
        }
        send(.accountSaved(account, passwordGiven: settings.desired && savedPassword != nil))
    }

    /// Allow Keychain Access succeeded in its macOS dialog. It never starts a sign-in on its own (SGN-4).
    func keychainAccessAllowed(password: String) {
        guard settings.desired else { return }
        connectionPassword = password
        send(.keychainAccessAllowed)
    }

    /// A typed code for the prompt the person saw. Throws when the prompt has ended or the code is malformed.
    func submitCode(_ text: String, for prompt: WorkID<PromptWork>) throws {
        guard codePrompt == prompt, case .signingIn(let signIn)? = machine.requestedPhase else {
            throw KVPNError.message("This verification prompt has ended.")
        }
        guard let code = SMSCode(text) else { throw KVPNError.message("Enter the six digits from the current KAIST text.") }
        send(.submitCode(prompt, code))
        guard case .signingIn(let current)? = machine.requestedPhase, current.id == signIn.id else {
            throw KVPNError.message("This sign-in can no longer accept a code. Choose Retry Now to request a new code.")
        }
    }

    /// A person-requested comparison adds two small DNS requests, never a throughput test or a sign-in.
    func compareRoutes(completion: @escaping () -> Void) {
        comparisonDone.append(completion)
        send(.compareRoutes)
        guard machine.comparison == nil else { return }
        let waiting = comparisonDone
        comparisonDone = []
        waiting.forEach { $0() }
    }

    /// The machine-readable state for `auto-kvpn status --json`. Never contains a password, cookie or code.
    func status() -> [String: Any] {
        let iso = ISO8601DateFormatter()
        let shown = display
        var tunnelStatus: [String: Any] = [:]
        if shown.connection == .connected {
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
        if shown.connection == .connected, let interface = helperStatus?.tunnel?.interface,
           let traffic = Statistics.traffic(interface: interface) {
            measured["received_bytes"] = traffic.received
            measured["sent_bytes"] = traffic.sent
        }
        return ["version": applicationVersion, "requested": settings.desired, "connection": shown.connection.rawValue,
                "build": ["app": applicationVersion, "helper": helperStatus?.build.version ?? "unknown",
                          "openconnect": helperStatus?.build.openConnect ?? "unknown"],
                "message": shown.sentence, "fix": shown.problem?.fix?.rawValue ?? NSNull(), "path": path,
                "tunnel": tunnelStatus, "statistics": measured]
    }

    // MARK: macOS

    /// Ask the helper for its status now, as when the panel opens, and act on any deadline that has passed.
    func refresh() {
        send(.refresh)
        send(.clock)
    }

    /// The one timer fired. Tests, which run without timers, call it after moving their clock.
    func timerFired() {
        send(.clock)
    }

    func networkChanged(_ available: Bool) {
        send(.networkChanged(available ? .online : .offline))
    }

    func setSleeping(_ asleep: Bool) {
        send(asleep ? .willSleep : .didWake)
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

    private static let timestamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}
