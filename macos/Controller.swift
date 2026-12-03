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
    /// Requested, but something outside the person's control stops it. Auto KVPN keeps trying.
    case waiting
    /// Requested, and only the person can fix what stops it. The menu offers the fix.
    case needsYou = "needs-you"
    case connected
}

final class Controller {
    var settings: AccountSettings
    private(set) var connection = Connection.off
    /// What happens now, or what is wrong, in one sentence.
    private(set) var message = "Disconnected."
    /// The first broken link while the connection is not up. Its fix is the one button the menu offers.
    private(set) var finding: Finding?
    /// The last check of the network, internet and KVPN server links.
    private(set) var path: PathReport?
    /// When the last path report arrived. A report is trusted for ten seconds after it arrived, however long
    /// its probes took, so a slow network cannot make every report stale on arrival.
    private var pathArrived = Date.distantPast
    private(set) var tunnel: [String: Any] = [:]
    private(set) var statistics = Statistics()
    /// A verification code is pending and must be typed by hand.
    private(set) var awaitingCode = false
    private(set) var activity: [String] = []
    private(set) var nextAttempt: Date?
    var changed: (() -> Void)?

    private var policy = RecoveryPolicy()
    private let authentication: AuthenticationSession
    private let save: (AccountSettings) throws -> Void
    private let password: (String) throws -> String
    private let now: () -> Date
    private let helperRequest: (([String: Any], @escaping ([String: Any]) -> Void) -> Void)?
    private let checkPath: (@escaping (PathReport) -> Void) -> Void
    private let probeKAIST: (String, @escaping (Double?) -> Void) -> Void
    private let observesSystem: Bool
    private let monitor = NWPathMonitor()
    private let worker = DispatchQueue(label: "local.auto-kvpn.controller")
    private let networkStore = SCDynamicStoreCreate(nil, "Auto KVPN network observer" as CFString, nil, nil)!
    private var online = false
    private var networkSignature = ""
    private var sleeping = false
    private var busy = false
    private var checking = false
    private var authenticating = false
    /// Set when only the person can continue: automatic attempts stop until Retry Now, Connect or a fix.
    private var blocked = false
    private var stopNeedsSaving = false
    /// Raised by every Disconnect, account change and new sign-in, so late replies of an earlier one are ignored.
    private var generation = 0
    /// KAIST answered through the current tunnel at least once, so a later silence means the tunnel broke.
    private var kaistAnswered = false
    private var kaistFailures = 0
    private var heartbeat: Timer?
    private var probeTimer: Timer?
    private var probing = false
    private var retry: Timer?
    private var deadline: Timer?
    private var wakeObservers: [NSObjectProtocol] = []

    init(settings: AccountSettings = AccountSettings.load(),
         authentication: AuthenticationSession = Authentication(),
         save: @escaping (AccountSettings) throws -> Void = { try $0.save() },
         password: @escaping (String) throws -> String = passwordForAccount,
         now: @escaping () -> Date = Date.init,
         observesSystem: Bool = true,
         helperRequest: (([String: Any], @escaping ([String: Any]) -> Void) -> Void)? = nil,
         checkPath: ((@escaping (PathReport) -> Void) -> Void)? = nil,
         probeKAIST: ((String, @escaping (Double?) -> Void) -> Void)? = nil) {
        self.settings = settings
        self.authentication = authentication
        self.save = save
        self.password = password
        self.now = now
        self.observesSystem = observesSystem
        self.helperRequest = helperRequest
        let checker = PathChecker()
        self.checkPath = checkPath ?? { checker.check(completion: $0) }
        self.probeKAIST = probeKAIST ?? { server, completion in
            DispatchQueue.global().async {
                let time = Probe.dnsRoundTrip(server: server, timeout: 5)
                DispatchQueue.main.async { completion(time) }
            }
        }
        guard observesSystem else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                let primary = SCDynamicStoreCopyValue(self.networkStore, "State:/Network/Global/IPv4" as CFString) as? [String: Any] ?? [:]
                let interface = primary["PrimaryInterface"] as? String ?? ""
                let router = primary["Router"] as? String ?? ""
                let addresses = SCDynamicStoreCopyValue(self.networkStore, "State:/Network/Interface/\(interface)/IPv4" as CFString) as? [String: Any] ?? [:]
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
            self.sleeping = true
            self.authentication.cancel()
            self.authenticating = false
            self.awaitingCode = false
            self.deadline?.invalidate()
            self.stopProbes()
            if self.settings.desired { self.show(.waiting, "This Mac is asleep. Auto KVPN reconnects after wake.") }
        })
        wakeObservers.append(notifications.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.sleeping = false
            self?.networkChanged(self?.online ?? false)
        })
        heartbeat = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
    }

    var isAwake: Bool { !sleeping }

    /// Disconnect is offered whenever something may still run or still needs to be stopped.
    var needsDisconnect: Bool {
        settings.desired || stopNeedsSaving || tunnel["running"] as? Bool == true ||
            !(tunnel["network_error"] as? String ?? "").isEmpty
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
        if connection == .connected {
            result[.signIn] = true
            result[.tunnel] = true
            if kaistFailures > 0 { result[.kaist] = false } else if kaistAnswered { result[.kaist] = true }
        }
        if let finding { result[finding.link] = false }
        return result
    }

    // MARK: Requests from the menu and the command

    func handle(_ body: [String: Any]) -> [String: Any] {
        guard body.count == 1, let operation = body["operation"] as? String else { return ["error": "Invalid request."] }
        switch operation {
        case "connect": connect()
        case "disconnect": disconnect()
        case "status": break
        case "activity": return ["activity": activity]
        default: return ["error": "Unsupported operation."]
        }
        return status()
    }

    func connect() {
        if settings.desired && !blocked { refresh(); return }
        settings.desired = true
        blocked = false
        do { try save(settings); stopNeedsSaving = false }
        catch {
            settings.desired = false
            show(.needsYou, "Could not save the connection request. Free disk space and choose Connect again.")
            return
        }
        path = nil
        refresh()
    }

    func disconnect() {
        settings.desired = false
        do { try save(settings); stopNeedsSaving = false }
        catch { stopNeedsSaving = true }
        generation += 1
        authentication.cancel()
        authenticating = false
        awaitingCode = false
        blocked = false
        retry?.invalidate()
        deadline?.invalidate()
        stopProbes()
        nextAttempt = nil
        show(.off, "Disconnecting.")
        callHelper(["operation": "stop"]) { [weak self] result in
            if let error = result["error"] as? String {
                self?.show(.needsYou, error, Finding(link: .tunnel, sentence: error, fix: .repairHelper))
            } else { self?.tunnel = result; self?.reconcile() }
        }
    }

    func retryNow() {
        if authenticating && awaitingCode {
            // The person gave up on a pending code: a new sign-in requests a fresh one.
            generation += 1
            authentication.cancel()
            authenticating = false
            awaitingCode = false
            deadline?.invalidate()
        }
        blocked = false
        retry?.invalidate()
        nextAttempt = nil
        path = nil
        policy.networkChanged()
        guard settings.desired else { return }
        if let error = tunnel["network_error"] as? String, !error.isEmpty {
            callHelper(["operation": "resume"]) { [weak self] result in self?.tunnel = result; self?.schedule(2) }
        } else { refresh() }
    }

    func updateAccount(username: String, realm: String) throws {
        generation += 1
        authentication.cancel()
        authenticating = false
        awaitingCode = false
        deadline?.invalidate()
        settings.username = username
        settings.realm = realm
        try save(settings)
        blocked = false
        nextAttempt = nil
        guard settings.desired else { return }
        if tunnel["running"] as? Bool == true {
            // The new account takes effect with a new sign-in, so the tunnel of the old one is closed.
            let token = generation
            callHelper(["operation": "stop"]) { [weak self] result in
                guard let self, self.generation == token else { return }
                self.tunnel = result
                self.reconcile()
            }
        } else { refresh() }
    }

    func submitCode(_ code: String) throws { try authentication.submit(code: code) }

    /// The machine-readable state for `auto-kvpn status --json`. Never contains a password, cookie or code.
    func status() -> [String: Any] {
        let iso = ISO8601DateFormatter()
        var tunnelStatus: [String: Any] = [:]
        if connection == .connected {
            tunnelStatus["interface"] = tunnel["interface"] as? String ?? ""
            tunnelStatus["address"] = tunnel["address"] as? String ?? ""
            tunnelStatus["routes"] = tunnel["routes"] as? String ?? ""
            if let since = statistics.connectedSince { tunnelStatus["connected_at"] = iso.string(from: since) }
            if let expiry = tunnel["expires_at"] as? Double, expiry > 0 {
                tunnelStatus["renews_at"] = iso.string(from: Date(timeIntervalSince1970: expiry))
            }
        }
        var path: [String: String] = [:]
        let known = links
        for link in PathLink.allCases { path[link.rawValue] = known[link].map { $0 ? "ok" : "broken" } ?? "unknown" }
        var measured: [String: Any] = ["interruptions_today": statistics.interruptionsToday,
                                       "longest_gap_today_seconds": Int(statistics.longestGapToday)]
        if let value = statistics.kaist.last?.milliseconds { measured["kaist_delay_ms"] = (value * 10).rounded() / 10 }
        if let value = statistics.internet.last?.milliseconds { measured["internet_delay_ms"] = (value * 10).rounded() / 10 }
        if connection == .connected, let interface = tunnel["interface"] as? String,
           let traffic = Statistics.traffic(interface: interface) {
            measured["received_bytes"] = traffic.received
            measured["sent_bytes"] = traffic.sent
        }
        return ["version": applicationVersion, "requested": settings.desired, "connection": connection.rawValue,
                "message": message, "fix": finding?.fix?.rawValue ?? NSNull(), "path": path,
                "tunnel": tunnelStatus, "statistics": measured]
    }

    // MARK: Reconciliation

    func refresh() {
        guard !busy, !sleeping else { return }
        busy = true
        let token = generation
        callHelper(["operation": "status"]) { [weak self] result in
            guard let self else { return }
            self.busy = false
            guard token == self.generation else { return }
            self.tunnel = result
            self.reconcile()
        }
    }

    private func callHelper(_ body: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        if let helperRequest { helperRequest(body, completion); return }
        worker.async {
            let result: [String: Any]
            do { result = try request(helperSocket, body) }
            catch { result = ["error": "The Auto KVPN system helper does not answer. Repair the installation."] }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func reconcile() {
        guard settings.desired else { reconcileStopped(); return }
        guard !sleeping else { return }
        if let error = tunnel["error"] as? String {
            show(.needsYou, error, Finding(link: .tunnel, sentence: error, fix: .repairHelper))
            return
        }
        if let networkError = tunnel["network_error"] as? String, !networkError.isEmpty {
            blocked = true
            show(.needsYou, networkError, Finding(link: .tunnel, sentence: networkError))
            return
        }
        let running = tunnel["running"] as? Bool == true
        if running, let expires = tunnel["expires_at"] as? Double, expires > 0, expires <= now().timeIntervalSince1970 {
            stopProbes()
            show(.connecting, "Renewing the session, which KAIST ends after ten hours.")
            busy = true
            callHelper(["operation": "stop"]) { [weak self] _ in
                self?.busy = false
                self?.schedule(2)
            }
            return
        }
        if running && tunnel["phase"] as? String == "connected" {
            policy.networkChanged()
            var sentence = "Connected."
            if let expires = tunnel["expires_at"] as? Double, expires > 0 {
                sentence += " Renews at \(Self.clock.string(from: Date(timeIntervalSince1970: expires)))."
            }
            show(.connected, sentence)
            startProbes()
            return
        }
        stopProbes()
        if running { show(.connecting, tunnel["message"] as? String ?? "Starting the tunnel."); return }
        guard !authenticating, !blocked else { return }
        if let nextAttempt, nextAttempt > now() { return }
        // Check the way to the KVPN server first, so no code is requested while it cannot be reached.
        guard let path, now().timeIntervalSince(pathArrived) < 10 else { startPathCheck(); return }
        if let found = path.finding {
            show(found.waiting ? .waiting : .needsYou, found.sentence, found)
            // Without any network the next change event starts the attempt. The slow check covers a missed event.
            schedule(found.link == .network && found.notifyAfter == nil ? 60 : policy.delayAfterFailure())
            return
        }
        if tunnel["session_available"] as? Bool == true {
            show(.connecting, "Restoring the existing VPN session.")
            busy = true
            callHelper(["operation": "resume"]) { [weak self] result in
                guard let self else { return }
                self.busy = false
                self.tunnel = result
                self.schedule(self.policy.delayAfterFailure())
            }
        } else { signIn() }
    }

    private func reconcileStopped() {
        stopProbes()
        if stopNeedsSaving {
            show(.needsYou, "Disconnect could not be saved. Free disk space and choose Disconnect again.")
        } else if let error = tunnel["network_error"] as? String, !error.isEmpty {
            show(.needsYou, error, Finding(link: .tunnel, sentence: error))
        } else if tunnel["error"] != nil {
            let sentence = "The system helper does not answer, so it is not known whether the tunnel stopped."
            show(.needsYou, sentence, Finding(link: .tunnel, sentence: sentence, fix: .repairHelper))
        } else if tunnel["running"] as? Bool == true {
            callHelper(["operation": "stop"]) { _ in }
            show(.off, "Disconnecting.")
        } else { show(.off, "Disconnected.") }
    }

    private func startPathCheck() {
        guard !checking else { return }
        checking = true
        if connection != .waiting && connection != .needsYou { show(.connecting, "Checking the network.") }
        let token = generation
        checkPath { [weak self] report in
            guard let self else { return }
            self.checking = false
            guard token == self.generation else { return }
            self.path = report
            self.pathArrived = self.now()
            self.reconcile()
        }
    }

    private func signIn() {
        let now = self.now()
        settings.signIns.removeAll { now.timeIntervalSince($0) >= 3600 }
        if settings.signIns.count >= 3, let first = settings.signIns.first {
            let next = first.addingTimeInterval(3600)
            let sentence = "Three sign-ins in the last hour, each with an SMS code. The next one is at \(Self.clock.string(from: next))."
            show(.waiting, sentence, Finding(link: .signIn, sentence: sentence, waiting: true, notifyAfter: 0))
            schedule(max(1, next.timeIntervalSince(now)))
            return
        }
        let password: String
        do {
            guard !settings.username.isEmpty else { throw KVPNError.message("No KAIST account is saved. Save it in Settings.") }
            password = try self.password(settings.username)
        } catch {
            blocked = true
            show(.needsYou, error.localizedDescription, Finding(link: .signIn, sentence: error.localizedDescription, fix: .account))
            return
        }
        do {
            settings.signIns.append(now)
            try save(settings)
            authenticating = true
            show(.connecting, "Signing in to KAIST.")
            try authentication.start(settings: settings, password: password) { [weak self] value in self?.authenticationEvent(value) }
            deadline?.invalidate()
            if observesSystem { deadline = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in
                guard let self else { return }
                self.authentication.cancel()
                self.authenticating = false
                self.awaitingCode = false
                self.blocked = true
                let sentence = "Sign-in took more than five minutes. Choose Retry Now when the KAIST sign-in service works."
                self.show(.needsYou, sentence, Finding(link: .signIn, sentence: sentence))
            } }
        } catch {
            authenticating = false
            blocked = true
            show(.needsYou, error.localizedDescription, Finding(link: .signIn, sentence: error.localizedDescription))
        }
    }

    private func authenticationEvent(_ value: [String: Any]) {
        guard settings.desired else { return }
        switch value["event"] as? String {
        case "code":
            if value["automatic"] as? Bool == true {
                awaitingCode = false
                show(.connecting, "Waiting for the SMS code. It is read from Messages as soon as it arrives.")
            } else {
                awaitingCode = true
                let sentence = value["message"] as? String ?? "Enter the SMS code sent to your phone."
                show(.needsYou, sentence, Finding(link: .signIn, sentence: sentence,
                                                  fix: Fix(smsReason: value["reason"] as? String) ?? .enterCode))
            }
        case "session":
            deadline?.invalidate()
            awaitingCode = false
            guard let cookie = value["cookie"] as? String, validCookie(cookie),
                  let lifetime = value["lifetime"] as? Double else { return }
            busy = true
            let token = generation
            show(.connecting, "Starting the tunnel.")
            callHelper(["operation": "start", "cookie": cookie, "lifetime": lifetime]) { [weak self] result in
                guard let self else { return }
                self.busy = false
                guard token == self.generation, self.settings.desired else { return }
                self.authenticating = false
                self.tunnel = result
                if let error = result["error"] as? String {
                    self.blocked = true
                    self.show(.needsYou, error, Finding(link: .tunnel, sentence: error))
                } else { self.schedule(2) }
            }
        case "error":
            deadline?.invalidate()
            authenticating = false
            awaitingCode = false
            let sentence = value["message"] as? String ?? "Sign-in failed."
            let kind = value["kind"] as? String
            if kind == "network" {
                // The sign-in service stopped answering: check the path again before the next attempt.
                path = nil
                show(.connecting, sentence)
                schedule(policy.delayAfterFailure())
            } else {
                blocked = true
                let fix: Fix? = kind == "code" ? Fix(smsReason: value["reason"] as? String) : kind == "account" ? .account : nil
                show(.needsYou, sentence, Finding(link: .signIn, sentence: sentence, fix: fix))
            }
        case "ended":
            if authenticating && !busy {
                authenticating = false
                awaitingCode = false
                blocked = true
                let sentence = "Sign-in ended without a session. Choose Retry Now."
                show(.needsYou, sentence, Finding(link: .signIn, sentence: sentence))
            }
        default: break
        }
    }

    func networkChanged(_ available: Bool) {
        let wasOnline = online
        online = available
        path = nil
        guard settings.desired, !sleeping else { changed?(); return }
        retry?.invalidate()
        nextAttempt = nil
        policy.networkChanged()
        if !available {
            authentication.cancel()
            authenticating = false
            awaitingCode = false
            deadline?.invalidate()
            stopProbes()
            let sentence = "No network. Auto KVPN connects when this Mac joins Wi-Fi or Ethernet."
            show(.waiting, sentence, Finding(link: .network, sentence: sentence, waiting: true, notifyAfter: nil))
        } else {
            // A running tunnel is rebuilt over the new network. Events come in bursts while a dock settles.
            if wasOnline || tunnel["running"] as? Bool == true {
                kaistAnswered = false
                callHelper(["operation": "resume"]) { _ in }
            }
            schedule(2)
        }
    }

    // MARK: Measurements while connected

    private func startProbes() {
        guard probeTimer == nil, !probing else { return }
        kaistAnswered = false
        kaistFailures = 0
        probing = true
        measure()
        guard observesSystem else { return }
        probeTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.measure() }
    }

    private func stopProbes() {
        probing = false
        probeTimer?.invalidate()
        probeTimer = nil
    }

    /// One delay sample each to KAIST through the tunnel and to the internet directly. KAIST falling silent
    /// twice after answering on this tunnel means the tunnel broke without OpenConnect noticing, so it is rebuilt.
    /// The probe timer calls this once a minute while connected.
    func measure() {
        let token = generation
        checkPath { [weak self] report in
            guard let self, token == self.generation, self.connection == .connected else { return }
            self.path = report
            self.pathArrived = self.now()
            if case .reachable(let time)? = report.internet { self.statistics.recordInternet(time, at: self.now()) }
            else { self.statistics.recordInternet(nil, at: self.now()) }
            self.changed?()
        }
        guard let server = (tunnel["dns"] as? [String])?.first else { return }
        probeKAIST(server) { [weak self] time in
            guard let self, token == self.generation, self.connection == .connected else { return }
            self.statistics.recordKAIST(time, at: self.now())
            if time != nil {
                self.kaistAnswered = true
                self.kaistFailures = 0
            } else if self.kaistAnswered {
                self.kaistFailures += 1
                if self.kaistFailures >= 2 {
                    self.kaistAnswered = false
                    self.kaistFailures = 0
                    self.note("KAIST stopped answering through the tunnel. Rebuilding it.")
                    self.callHelper(["operation": "resume"]) { [weak self] result in self?.tunnel = result; self?.schedule(2) }
                }
            }
            self.changed?()
        }
    }

    // MARK: State

    private func schedule(_ seconds: TimeInterval) {
        retry?.invalidate()
        nextAttempt = now().addingTimeInterval(seconds)
        guard observesSystem else { changed?(); return }
        retry = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.nextAttempt = nil
            self?.refresh()
        }
        changed?()
    }

    private func show(_ value: Connection, _ sentence: String, _ cause: Finding? = nil) {
        finding = cause
        if connection != value || message != sentence { note("\(value.rawValue): \(sentence)") }
        connection = value
        message = sentence
        statistics.update(connected: value == .connected, requested: settings.desired, awake: !sleeping, at: now())
        changed?()
    }

    private func note(_ text: String) {
        activity.append("\(Self.timestamp.string(from: now())) \(text)")
        if activity.count > 200 { activity.removeFirst(activity.count - 200) }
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

extension Fix {
    /// The sign-in worker's reason that Messages could not be read (see kvpn_sms.SMSError).
    init?(smsReason: String?) {
        switch smsReason {
        case "permission": self = .fullDiskAccess
        case "no-messages": self = .messages
        default: return nil
        }
    }
}
