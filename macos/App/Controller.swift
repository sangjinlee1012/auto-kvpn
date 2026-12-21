// Runs the connection machine in the logged-in user session. Turns macOS callbacks, helper replies, sign-in
// worker messages and one timer into events, executes the machine's effects and publishes what it shows.
// It decides nothing: every decision is in Machine.handle (ConnectionMachine.swift).
import AppKit
import Network
import SystemConfiguration

/// The runner of the connection machine. See the file's purpose above.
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
    /// The bytes received and sent on a network interface since it came up, nil when the Mac has none of that
    /// name. The one way the app reads them, so a test gives its own and never reads the real tunnel's.
    let traffic: (String) -> (received: UInt64, sent: UInt64)?
    private var queue: [Event] = []
    private var handling = false
    private var timer: Timer?
    /// Read for the requested connection only. Renewal never reopens Keychain after a successful read.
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
    private let probeKAIST: ([String], String, @escaping (DNSCheck) -> Void) -> Void
    private let compareRouteDelays: (String, String, String, TimeInterval, @escaping (ProbeOutcome, ProbeOutcome) -> Void) -> Void
    /// The path failures last written to the diagnostic messages, so a retry that fails the same way adds none.
    private var notedPathFailures: [String] = []
    private let observesSystem: Bool
    private let monitor = NWPathMonitor()
    private let worker = DispatchQueue(label: "local.auto-kvpn.controller")
    private let networkStore = SCDynamicStoreCreate(nil, "Auto KVPN network observer" as CFString, nil, nil)
    /// One `networkChanged` per real change, because a dock produces bursts of path updates.
    private var networkSignature = ""
    private var wakeObservers: [NSObjectProtocol] = []

    init(settings: AccountSettings = AccountSettings.load(),
         authentication: AuthenticationSession = Authentication(),
         save: @escaping (AccountSettings) throws -> Void = { try $0.save() },
         password: @escaping (String) throws -> String = { try passwordForAccount($0) },
         now: @escaping () -> Date = Date.init,
         observesSystem: Bool = true,
         helperRequest: ((HelperRequest, @escaping (HelperReply) -> Void) -> Void)? = nil,
         checkPath: ((@escaping (PathReport) -> Void) -> Void)? = nil,
         probeKAIST: (([String], String, @escaping (DNSCheck) -> Void) -> Void)? = nil,
         compareRouteDelays: ((String, String, String, TimeInterval, @escaping (ProbeOutcome, ProbeOutcome) -> Void) -> Void)? = nil,
         recordActivity: ((ActivityChange) -> Void)? = nil,
         traffic: @escaping (String) -> (received: UInt64, sent: UInt64)? = { Statistics.traffic(interface: $0) }) {
        self.settings = settings
        self.traffic = traffic
        self.authentication = authentication
        self.save = save
        self.password = password
        self.now = now
        self.recordActivity = recordActivity
        self.observesSystem = observesSystem
        self.helperRequest = helperRequest
        let commit = Bundle.main.object(forInfoDictionaryKey: "AutoKVPNCommit") as? String
        machine = Machine(requested: settings.desired, account: Account(username: settings.username, realm: settings.realm),
                          codeDelivery: settings.codeDelivery, settingsProblem: settings.loadFailure,
                          build: commit.map { "\(applicationVersion) (\($0))" } ?? applicationVersion, at: now())
        statistics = Statistics(startedAt: now())
        let checker = PathChecker()
        invalidatePathCheck = checker.invalidate
        self.checkPath = checkPath ?? { checker.check(completion: $0) }
        self.probeKAIST = probeKAIST ?? { servers, interface, completion in
            DispatchQueue.global().async {
                let check = Probe.dnsCheck(servers: servers, interface: interface, timeout: KAISTQuestion.budget)
                DispatchQueue.main.async { completion(check) }
            }
        }
        self.compareRouteDelays = compareRouteDelays ?? { server, tunnel, physical, seconds, completion in
            DispatchQueue.global().async {
                let result = Probe.compareRoutes(server: server, tunnel: tunnel, physical: physical, timeout: seconds)
                DispatchQueue.main.async { completion(result.viaVPN, result.direct) }
            }
        }
        guard observesSystem else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                guard let self else { return }
                func value(_ key: String) -> [String: Any] {
                    self.networkStore.flatMap { SCDynamicStoreCopyValue($0, key as CFString) as? [String: Any] } ?? [:]
                }
                let ipv4 = value("State:/Network/Global/IPv4")
                let ipv6 = value("State:/Network/Global/IPv6")
                let interface = ipv4["PrimaryInterface"] as? String ?? ipv6["PrimaryInterface"] as? String ?? ""
                let signature = NetworkSignature.of(
                    status: "\(path.status)", ipv4: ipv4,
                    ipv4Addresses: value("State:/Network/Interface/\(interface)/IPv4")["Addresses"] as? [String] ?? [],
                    ipv6: ipv6, ipv6Addresses: value("State:/Network/Interface/\(interface)/IPv6")["Addresses"] as? [String] ?? [])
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
        case .startSignIn(let id, let account, let delivery, let deadline):
            var signInSettings = settings
            signInSettings.username = account.username
            signInSettings.realm = account.realm
            signInSettings.codeDelivery = delivery
            do {
                guard let password = connectionPassword else { throw KVPNError.message("No password in memory.") }
                try authentication.start(settings: signInSettings, password: password, expiresAt: deadline, event: { [weak self] value in
                    if value["event"] as? String == "ended" { self?.send(.workerEnded(id)); return }
                    guard let message = WorkerMessage(worker: value) else {
                        self?.note(WorkerMessage.unreadable(worker: value))
                        return
                    }
                    if let fields = WorkerMessage.confirmationFields(worker: value) { self?.note(fields) }
                    self?.send(.worker(id, message))
                }, note: { [weak self] in self?.note($0) })
            } catch {
                note("The sign-in worker could not start: \(error.localizedDescription)")
                send(.worker(id, .failed(.couldNotStart)))
            }
        case .submitCode(let id, let code):
            do { try authentication.submit(code: code.digits) }
            catch {
                note("The sign-in worker did not take the code: \(error.localizedDescription)")
                send(.worker(id, .failed(.endedWithoutSession)))
            }
        case .confirmReplacement(let id):
            do { try authentication.confirmReplacement() }
            catch {
                note("The sign-in worker did not take the confirmation: \(error.localizedDescription)")
                send(.worker(id, .failed(.endedWithoutSession)))
            }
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
            checkPath { [weak self] report in
                guard let self else { return }
                let failures = report.failureReasons
                if failures != notedPathFailures { failures.forEach(note) }
                notedPathFailures = failures
                send(.pathReported(id, report))
            }
        case .cancelPathChecks:
            invalidatePathCheck()
        case .probeKAIST(let id, let question):
            probeKAIST(question.servers, question.interface) { [weak self] check in
                guard let self else { return }
                // A server that gave no answer is noted even when the next one answered, so a silent resolver
                // shows in the diagnostic messages before the check fails as a whole.
                for failure in check.failures { note("KAIST check through \(question.interface): \(failure)") }
                send(.kaistProbed(id, check))
            }
        case .compareRoutes(let id, let destination, let tunnel, let physical, let seconds):
            compareRouteDelays(destination, tunnel, physical, seconds) { [weak self] vpn, direct in
                guard let self else { return }
                let failures = RouteComparison(time: now(), destination: destination, viaVPN: vpn, direct: direct).failures
                for failure in failures { note("Route comparison: \(failure)") }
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
        let shown = Display(machine, at: time)
        let earlier = Display(before, at: time)
        if shown.connection != earlier.connection || shown.sentence != earlier.sentence {
            note("\(shown.connection.title): \(shown.sentence)")
        }
        statistics.recordMarks(HistoryMark.marks(for: event, from: before, to: machine, at: time), at: time)
        // A person's action that the machine accepted counts as an intervention in the gap it ends.
        switch event {
        case .retryNow, .sendCodeByEmail, .replaceOtherSession, .submitCode, .accountSaved, .keychainAccessAllowed:
            if machine.connection != before.connection { statistics.noteIntervention() }
        default:
            break
        }
        let requested: Bool
        if case .requested = machine.connection { requested = true } else { requested = false }
        let awake = machine.environment.awake
        // A renewal that completes in this transition still keeps its outage out of the recovery count.
        let renewal = renewalRecord(of: machine) ?? renewalRecord(of: before)
        // A code wait, typed or read from Messages, and sleep are not problems on their own.
        let cause = shown.codePrompt != nil || !awake ? nil : machine.requestedPhase?.problem?.activityCause
        let recordsRecovery = renewal == nil || renewal?.neededAction == true || problems.hasPendingProblem || cause != nil
        let recoveries = statistics.automaticRecoveries + statistics.recoveriesNeedingAttention
        statistics.update(connected: machine.tunnelUp, requested: requested, awake: awake,
                          needsAttention: ObservedState.awaitsPerson(shown.mover), recordsRecovery: recordsRecovery, at: time)
        let recovery = statistics.automaticRecoveries + statistics.recoveriesNeedingAttention > recoveries ? statistics.lastRecovery : nil
        var codeRequest: CodeRequestReply?
        if case .requested(let request) = machine.connection { codeRequest = request.codeRequest }
        for change in problems.observe(at: time, requested: requested, awake: awake, connected: machine.tunnelUp,
                                       cause: cause, recovery: recovery, codeRequest: codeRequest) {
            recordActivity?(change)
        }
    }

    private func renewalRecord(of machine: Machine) -> RenewalRecord? {
        guard case .requested(let request) = machine.connection else { return nil }
        return request.renewal
    }

    // MARK: What the panel, the menu and the command read

    /// Everything shown of the connection now. The one source of the state, sentence, problem, fix, deadline
    /// and controls.
    var display: Display { Display(machine, at: now()) }
    /// The runner's clock, which tests move by hand.
    var clock: Date { now() }
    /// The last check of the network, internet and KVPN server links.
    var path: PathReport? { machine.environment.lastPath }
    var helperStatus: HelperStatus? { machine.helper.status }

    /// The session's expiry, from the lifetime KAIST reported at sign-in. A working session is never ended
    /// early: renewal begins once this time has passed and the transport has closed.
    var renewsAt: Date? { helperStatus?.session.times?.expiresAt }

    /// True only after the helper confirms that the requested stop and cleanup have finished.
    var disconnectConfirmed: Bool {
        if case .off = machine.connection { return true }
        return false
    }

    // MARK: Requests from the menu and the command

    /// One request of the `auto-kvpn` command.
    func handle(_ body: [String: Any]) -> CommandReply {
        guard body.count == 1, let operation = body["operation"] as? String else { return .error("Invalid request.") }
        switch operation {
        case "connect":
            connect()
            if !settings.desired { return .error(display.sentence) }
        case "disconnect":
            if case .failed(let problem) = disconnect() {
                return .error("The tunnel is stopping, but the saved connection choice could not be updated. " + problem.sentence)
            }
        case "status": break
        case "activity": return .activity(activity)
        default: return .error("Unsupported operation.")
        }
        return .status(status())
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

    /// Replace Other Session for the verified sign-in the person saw.
    func replaceOtherSession(_ signIn: WorkID<SignInWork>) {
        guard display.actions.contains(.replaceOtherSession(signIn)) else { return }
        send(.replaceOtherSession(signIn))
    }

    func retryNow() {
        guard display.actions.contains(.retryNow) else { return }
        send(.retryNow)
    }

    /// Send Code by Email, where the display offers it: a new sign-in whose code KAIST sends by email, this once.
    func sendCodeByEmail() {
        guard display.actions.contains(.sendCodeByEmail) else { return }
        send(.sendCodeByEmail)
    }

    /// Sign In Again after an expired or refused consent: a new sign-in, which may send a new code.
    func signInAgain() {
        guard display.actions.contains(.signInAgain) else { return }
        send(.retryNow)
    }

    /// Renew Session… for the session the person saw.
    func renewSession(_ times: SessionTimes) {
        guard display.actions.contains(.renewSession(times)) else { return }
        send(.renewSession(times))
    }

    /// Save in Account settings. Another account during an outstanding SMS request is refused.
    func updateAccount(username: String, realm: String, savedPassword: String? = nil) throws {
        let account = Account(username: username, realm: realm)
        let differentAccount = account != machine.account
        if differentAccount, let refusal = display.accountChangeRefusal { throw KVPNError.message(refusal) }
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

    /// How the verification code arrives, chosen in Setup. It applies from the next sign-in, and never to one that
    /// is running.
    func setCodeDelivery(_ delivery: CodeDelivery) throws {
        var updated = settings
        updated.codeDelivery = delivery
        try save(updated)
        settings = updated
        send(.codeDeliverySaved(delivery))
    }

    /// Allow Keychain Access succeeded in its macOS dialog. It never starts a sign-in on its own.
    func keychainAccessAllowed(password: String) {
        guard settings.desired else { return }
        connectionPassword = password
        send(.keychainAccessAllowed)
    }

    /// A typed code for the prompt the person saw. Throws when the prompt has ended or the code is malformed.
    func submitCode(_ text: String, for prompt: WorkID<PromptWork>) throws {
        guard display.actions.contains(.enterCode(prompt)), case .signingIn(let signIn)? = machine.requestedPhase else {
            throw KVPNError.message("This verification prompt has ended.")
        }
        guard let code = SMSCode(text) else { throw KVPNError.message("Enter the six digits of the current code.") }
        send(.submitCode(prompt, code))
        guard case .signingIn(let current)? = machine.requestedPhase, current.id == signIn.id else {
            throw KVPNError.message("This sign-in can no longer accept a code. Choose Request New Code for another code.")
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

    /// The machine-readable state for `auto-kvpn status --json`.
    func status() -> StatusReport {
        let time = now()
        let shown = Display(machine, at: time)
        let connected = shown.connection == .connected
        var tunnel = StatusReport.Tunnel()
        if connected {
            tunnel.interface = helperStatus?.tunnel?.interface ?? ""
            tunnel.address = helperStatus?.tunnel?.address ?? ""
            tunnel.routes = helperStatus?.tunnel?.routes.rawValue ?? ""
            tunnel.connectedAt = statistics.connectedSince
            tunnel.renewsAt = renewsAt
            if case .held(let times)? = helperStatus?.session { tunnel.sessionStartedAt = times.startedAt }
        }
        var path: [String: String] = [:]
        for link in PathLink.allCases { path[link.rawValue] = shown.links[link].map { $0 ? "ok" : "broken" } ?? "unknown" }
        let recovery = statistics.lastRecovery.map {
            StatusReport.LastRecovery(completedAt: $0.completedAt, seconds: $0.seconds, neededAttention: $0.neededAttention)
        }
        // One decimal place: the probes' resolution, without float noise.
        let tenth: (Double) -> Double = { ($0 * 10).rounded() / 10 }
        var measured = StatusReport.Measured(
            interruptionsToday: statistics.interruptionsToday, longestGapTodaySeconds: Int(statistics.longestGapToday),
            monitoringSince: statistics.monitoringSince, automaticRecoveries: statistics.automaticRecoveries,
            recoveriesNeedingAttention: statistics.recoveriesNeedingAttention, expiryRenewals: statistics.scheduledRenewals,
            requestedRenewals: statistics.requestedRenewals, lastRecovery: recovery,
            firstConnectedAt: statistics.firstConnectedAt, lastRenewalAt: statistics.lastRenewalAt,
            vpnCheck: StatusReport.Check(ProbeSummary(statistics.kaist, at: time)),
            networkCheck: StatusReport.Check(ProbeSummary(statistics.internet, at: time)),
            kaistDelayMs: statistics.kaist.last?.milliseconds.map(tenth),
            internetDelayMs: statistics.internet.last?.milliseconds.map(tenth))
        if connected, let interface = helperStatus?.tunnel?.interface, let traffic = traffic(interface) {
            measured.receivedBytes = traffic.received
            measured.sentBytes = traffic.sent
        }
        return StatusReport(
            format: FormatVersions.statusReport, version: applicationVersion, requested: settings.desired,
            connection: shown.connection, mover: shown.mover.reported,
            build: StatusReport.Build(app: applicationVersion, helper: helperStatus?.build.version ?? "unknown",
                                      openconnect: helperStatus?.build.openConnect ?? "unknown"),
            message: shown.sentence, fix: shown.fix?.rawValue, deadline: shown.deadline?.date, path: path,
            tunnel: tunnel, statistics: measured)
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
