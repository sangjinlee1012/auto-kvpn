// Explores every state the connection machine reaches from launch, under a stated abstraction, by applying a
// declared, finite set of representative events to one machine of each abstract state. The reachable-state tests
// and the generated state diagram read its result. Nothing here runs a timer, a helper, a worker or the Keychain.
import Foundation
@testable import KVPNCore

/// One machine the exploration reached, with its clock and what the helper holds.
struct ExploredState {
    var machine: Machine
    var now: Date
    /// Whether the helper holds a session, so that its replies can say so. It holds one after the app starts a
    /// tunnel, at launch when an earlier run left one, and until a stop or KAIST's end of the session.
    var helperHolds: Bool
}

/// One event the exploration applies, with the cause the diagram names it by.
struct ExplorationStep {
    let event: Event
    /// "Connect", "helper", "sign-in worker", "timer" and so on: what made the transition happen.
    let cause: String
    /// The time the clock moves to before the event, for the timer.
    var at: Date?
}

/// One transition between abstract states.
struct ExploredTransition: Hashable {
    /// The positions of the two states in `StateExplorer.order`.
    let from: Int
    let to: Int
    let cause: String
}

/// The reachable abstract states of the connection machine and the transitions between them.
///
/// The abstraction (`key`) keeps what decides what the person sees and what the machine does next: the region, the
/// phase with its step and what it waits for, the credential, whether a renewal runs, the helper's last status as
/// transport, session and network kinds, the helper's problem, whether the Mac is awake and online, and the display's
/// state, problem, fix, controls and sentence with clock times removed. It ignores times, identifiers, the backoff
/// count, the poll schedule, the route comparison and the last path report. One concrete machine stands for each
/// abstract state, and only it is explored further, so a state reachable only through a hidden difference, such as
/// the fifth retry's delay, is not seen.
struct StateExplorer {
    static let start = Date(timeIntervalSince1970: 1_000_000)
    static let account = Account(username: "synthetic", realm: "KAIST Members")
    /// An identity no request of the machine holds, for replies to requests whose identity the machine does not keep,
    /// such as the status request of Connect, and for unsolicited replies.
    static let unknownRequest = WorkID<HelperRequestWork>(value: 999_999)

    /// The concrete representative of each abstract state, by its key.
    private(set) var states: [String: ExploredState] = [:]
    /// Each key's position in `order`.
    private(set) var index: [String: Int] = [:]
    /// The keys in the order they were found, so that results read the same on every run.
    private(set) var order: [String] = []
    private(set) var transitions: Set<ExploredTransition> = []
    /// Concrete transitions applied, counted with repeats.
    private(set) var applied = 0

    /// Explore from the launches: a saved Connect and a saved Disconnect, each with a helper that holds a session from
    /// an earlier run and one that does not, and unreadable settings.
    static func explore() -> StateExplorer {
        var explorer = StateExplorer()
        let seed = UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 0, 0, 0, 0, 0, 0, 0, 0))
        let requested = Machine(requested: true, account: account, build: "test", at: start, seed: seed)
        let stopped = Machine(requested: false, account: account, build: "test", at: start, seed: seed)
        let unreadable = Machine(requested: false, account: account,
                                 settingsProblem: .settingsUnreadable(path: "preferences.json", format: nil), build: "test", at: start, seed: seed)
        let launches = [(requested, true), (requested, false), (stopped, true), (stopped, false), (unreadable, false)]
        var queue: [String] = []
        for (machine, holds) in launches {
            let state = ExploredState(machine: machine, now: start, helperHolds: holds)
            let key = Self.key(state)
            if explorer.states[key] == nil {
                explorer.states[key] = state
                explorer.index[key] = explorer.order.count
                explorer.order.append(key)
                queue.append(key)
            }
        }
        // Breadth first, one level at a time. The successors of a level are found in parallel, because each is a pure
        // function of its state, and merged in the level's order, so every run finds the states in the same order.
        while !queue.isEmpty {
            let level = queue.compactMap { key in explorer.states[key].map { (key, $0) } }
            queue = []
            var found = [[(cause: String, key: String, state: ExploredState)]](repeating: [], count: level.count)
            found.withUnsafeMutableBufferPointer { results in
                DispatchQueue.concurrentPerform(iterations: level.count) { position in
                    let state = level[position].1
                    results[position] = Self.steps(state).flatMap { step in
                        Self.apply(step, to: state).map { (step.cause, Self.key($0), $0) }
                    }
                }
            }
            for (position, successors) in found.enumerated() {
                guard let from = explorer.index[level[position].0] else { continue }
                for successor in successors {
                    explorer.applied += 1
                    if explorer.states[successor.key] == nil {
                        explorer.states[successor.key] = successor.state
                        explorer.index[successor.key] = explorer.order.count
                        explorer.order.append(successor.key)
                        queue.append(successor.key)
                    }
                    explorer.transitions.insert(ExploredTransition(from: from, to: explorer.index[successor.key] ?? 0,
                                                                   cause: successor.cause))
                }
            }
        }
        return explorer
    }

    /// The event applied to the state, followed by the result of a silent password read when the machine asked for
    /// one, because the runner reads it at once and queues the result next (`Controller.execute`). Each read result
    /// is its own successor.
    static func apply(_ step: ExplorationStep, to state: ExploredState) -> [ExploredState] {
        var next = state
        if let at = step.at { next.now = at }
        let effects = next.machine.handle(step.event, at: next.now)
        // What the helper holds follows the requests the machine sends, and KAIST's end of a session.
        for case .sendHelper(_, let request) in effects {
            if case .start = request { next.helperHolds = true }
            if request == .stop { next.helperHolds = false }
        }
        if case .helperReplied(_, .status(let status)) = step.event, case .ended = status.session { next.helperHolds = false }
        guard effects.contains(where: { if case .readPassword = $0 { return true }; return false }) else { return [next] }
        return readResults.map { result in
            var read = next
            _ = read.machine.handle(.passwordRead(result), at: read.now)
            return read
        }
    }

    static let readResults: [PasswordReadResult] = [.read, .failed(.denied(-25337)), .failed(.missing)]

    // MARK: The events

    /// The helper statuses a reply can carry, as what the helper holds allows. Without a session: stopped and clean,
    /// a transport still stopping, and network failures that the helper retries and that it does not. With one: a
    /// running tunnel, a reconnecting or stopping transport, the session without a transport, alone or with either
    /// network failure, and the session ended at expiry.
    static func statuses(at now: Date, holds: Bool) -> [HelperStatus] {
        let held = SessionTimes(startedAt: now.addingTimeInterval(-3600), expiresAt: now.addingTimeInterval(32_400))
        let transport = TransportID(startedAt: start)
        var connected = HelperStatus.stopped
        connected.transport = .connected(transport)
        connected.tunnel = TunnelNetwork(interface: "utun7", address: "10.1.2.3", dns: ["192.0.2.53"], routes: .split)
        connected.session = .held(held)
        var reconnecting = connected
        reconnecting.transport = .reconnecting(transport)
        reconnecting.tunnel = nil
        var stopping = connected
        stopping.transport = .stopping(transport)
        stopping.tunnel = nil
        var heldOnly = HelperStatus.stopped
        heldOnly.session = .held(held)
        var ended = HelperStatus.stopped
        ended.session = .ended(SessionTimes(startedAt: now.addingTimeInterval(-36_000), expiresAt: now.addingTimeInterval(-1)))
        var retried = HelperStatus.stopped
        retried.network = .failed(.hookFailed)
        var personal = HelperStatus.stopped
        personal.network = .failed(.routeConflict)
        var cleanup = HelperStatus.stopped
        cleanup.network = .cleanupPending(.cleanupPending)
        var closing = HelperStatus.stopped
        closing.transport = .stopping(transport)
        var heldRetried = heldOnly
        heldRetried.network = .failed(.hookFailed)
        var heldPersonal = heldOnly
        heldPersonal.network = .failed(.routeConflict)
        return holds ? [connected, reconnecting, stopping, heldOnly, heldRetried, heldPersonal, ended]
            : [.stopped, closing, retried, personal, cleanup]
    }

    static let good = PathReport(
        network: NetworkObservation(service: "Wi-Fi", interface: "en0", address: "192.0.2.10", dnsServers: ["192.0.2.1"]),
        internet: .reachable(milliseconds: 9), server: .reachable(milliseconds: 8))

    /// A working path, no network, an unreachable server, and a captive portal.
    static let paths: [PathReport] = [
        good,
        PathReport(network: nil, internet: nil, server: nil),
        PathReport(network: good.network, internet: .reachable(milliseconds: 9), server: .unreachable(.noAnswer(seconds: 5))),
        PathReport(network: good.network, internet: .captivePortal, server: .unreachable(.noAnswer(seconds: 5))),
    ]

    /// The messages a sign-in worker can send, with deadlines from `now`.
    static func workerMessages(at now: Date) -> [WorkerMessage] {
        [.requestingCode,
         .waitingForCode(automatic: true, unreadable: nil, deadline: nil),
         .waitingForCode(automatic: false, unreadable: nil, deadline: nil),
         .waitingForCode(automatic: false, unreadable: .permission, deadline: nil),
         .codeRead,
         .consentNeeded(deadline: now.addingTimeInterval(120)),
         .session(SignInSession(cookie: "synthetic-cookie", lifetime: 36_000, authenticatedAt: now)),
         .session(SignInSession(cookie: "synthetic-cookie", lifetime: 0, authenticatedAt: now)),
         .invalidSession,
         .failed(.serviceUnreachable(httpStatus: nil, afterSMS: false)),
         .failed(.accountRejected),
         .failed(.codeRequestRefused),
         .failed(.codeTimedOut(unreadable: nil)),
         .failed(.consentExpired),
         .failed(.unexpected(errorType: "ValueError"))]
    }

    /// Every event that can reach the machine in `state`: the person's actions that the runner lets through, the
    /// replies to the work it waits for, macOS and the timer.
    static func steps(_ state: ExploredState) -> [ExplorationStep] {
        let machine = state.machine
        let now = state.now
        let display = Display(machine, at: now)
        var steps: [ExplorationStep] = []
        func add(_ event: Event, _ cause: String) { steps.append(ExplorationStep(event: event, cause: cause)) }

        // The person and the command. Connect and Disconnect always reach the machine, as from `auto-kvpn`. The
        // other controls only while the display offers them, as `Controller` checks.
        add(.connect(.saved), "Connect")
        add(.connect(.failed(.choiceNotSaved(.connect))), "Connect, not saved")
        add(.disconnect(.saved), "end")
        add(.disconnect(.failed(.choiceNotSaved(.disconnect))), "end, not saved")
        for control in ExploredControl.offered(display) {
            if let event = control.event, control.kind != .connect, control.kind != .end { add(event, control.title) }
        }
        let requested: Bool
        if case .requested = machine.connection { requested = true } else { requested = false }
        add(.accountSaved(account, passwordGiven: requested), "Save in Account")
        if requested { add(.keychainAccessAllowed, "Allow Keychain Access…") }
        add(.refresh, "panel opened")

        // The helper: a reply to each request the machine waits for, or, when it keeps none, to one it does not keep. The
        // machine reads a status by its content wherever it does not wait for a reply of its own.
        var requests: [WorkID<HelperRequestWork>] = []
        if let poll = machine.helper.poll { requests.append(poll) }
        switch machine.connection {
        case .disconnecting(let stopping): if let stop = stopping.stop { requests.append(stop) }
        case .requested(let request):
            switch request.phase {
            case .closingSession(let closing): if let stop = closing.stop { requests.append(stop) }
            case .recovering(let recovery): if let resume = recovery.request { requests.append(resume) }
            case .startingTunnel(let start): if let id = start.request { requests.append(id) }
            default: break
            }
        case .off: break
        }
        if requests.isEmpty { requests.append(unknownRequest) }
        let replies: [HelperReply] = statuses(at: now, holds: state.helperHolds).map { .status($0) }
            + [.refused(.sessionRequired), .refused(.operationFailed), .unanswered, .incompatible(found: nil)]
        for id in requests { for reply in replies { add(.helperReplied(id, reply), "helper") } }

        if case .requested(let request) = machine.connection {
            switch request.phase {
            case .signingIn(let signIn):
                for message in workerMessages(at: now) { add(.worker(signIn.id, message), "sign-in worker") }
                add(.workerEnded(signIn.id), "sign-in worker")
            case .checkingPath(let check):
                for path in paths { add(.pathReported(check.id, path), "path check") }
            case .verifying(let verifying):
                if let probe = verifying.probe.inFlight {
                    add(.kaistProbed(probe, .answer(12)), "KAIST check")
                    add(.kaistProbed(probe, .answer(nil)), "KAIST check")
                }
            case .connected(let up):
                if let probe = up.probe.inFlight {
                    add(.kaistProbed(probe, .answer(12)), "KAIST check")
                    add(.kaistProbed(probe, .answer(nil)), "KAIST check")
                }
            default: break
            }
        }

        // macOS.
        add(.networkChanged(.online), "network change")
        add(.networkChanged(.offline), "network change")
        if machine.environment.awake { add(.willSleep, "sleep") } else { add(.didWake, "wake") }

        // The timer, at the machine's next deadline.
        if let deadline = machine.nextDeadline {
            steps.append(ExplorationStep(event: .clock, cause: "timer", at: max(deadline, now)))
        }
        return steps
    }

    // MARK: The abstraction

    /// The abstract state of `state`. See the type's purpose for what it keeps and ignores.
    static func key(_ state: ExploredState) -> String {
        let machine = state.machine
        let display = Display(machine, at: state.now)
        var parts: [String] = ["holds:\(state.helperHolds)"]
        switch machine.connection {
        case .off(let off): parts.append("off " + kind(off.problem))
        case .disconnecting(let stopping):
            parts.append("disconnecting stop:\(stopping.stop != nil) choice:\(kind(stopping.choiceProblem)) refused:\(stopping.refused.map { "\($0)" } ?? "-")")
        case .requested(let request):
            parts.append("requested " + phase(request.phase))
            parts.append("credential:" + credential(request.credential))
            parts.append("renewal:" + (request.renewal.map { "\($0.trigger) action:\($0.neededAction)" } ?? "-"))
            parts.append("emailOnce:\(request.emailOnce)")
        }
        if let status = machine.helper.status {
            parts.append("helper transport:\(status.transport.id != nil) session:\(status.session.kind) network:\(sanitize("\(status.network)"))")
        } else {
            parts.append("helper:unknown")
        }
        parts.append("helperProblem:" + kind(machine.helper.problem))
        parts.append("awake:\(machine.environment.awake)")
        parts.append("shows:\(display.connection) problem:\(kind(display.problem)) fix:\(display.fix.map { $0.rawValue } ?? "-")")
        parts.append("controls:" + display.actions.map(controlKind).sorted().joined(separator: ",")
                     + " retry:\(display.retryTitle ?? "-")")
        parts.append("sentence:" + sanitize(display.sentence))
        return parts.joined(separator: " | ")
    }

    /// The kind of a control, without the identity or times it carries.
    static func controlKind(_ action: Action) -> String {
        switch action {
        case .connect: return "connect"
        case .end(let control): return control.title
        case .retryNow: return "retry"
        case .sendCodeByEmail: return "emailCode"
        case .signInAgain: return "signInAgain"
        case .renewSession: return "renew"
        case .replaceOtherSession: return "replace"
        case .enterCode: return "enterCode"
        case .compareRoutes: return "compare"
        case .changeAccount: return "changeAccount"
        }
    }

    static func phase(_ phase: Phase) -> String {
        switch phase {
        case .observing: return "observing"
        case .checkingPath(let check): return "checkingPath rechecking:" + kind(check.rechecking)
        case .readingPassword(let read): return "readingPassword \(read.then) keeping:\(read.keeping != nil)"
        case .recovering(let recovery):
            return "recovering \(recovery.cause) request:\(recovery.request != nil) retry:\(recovery.retryAt != nil)"
        case .closingSession(let closing): return "closingSession \(closing.reason) stop:\(closing.stop != nil)"
        case .signingIn(let signIn):
            let delivery = signIn.delivery.rawValue
            switch signIn.step {
            case .started: return "signingIn \(delivery) started"
            case .requestingSMS: return "signingIn \(delivery) requestingSMS"
            case .awaitingCode(let wait): return "signingIn \(delivery) awaitingCode \(wait.entry)"
            case .awaitingConsent: return "signingIn \(delivery) awaitingConsent"
            case .finishing(let after): return "signingIn \(delivery) finishing \(after)"
            }
        case .startingTunnel(let start): return "startingTunnel request:\(start.request != nil)"
        case .verifying(let verifying): return "verifying inFlight:\(verifying.probe.inFlight != nil) missed:\(verifying.probe.missedOnce)"
        case .connected(let up): return "connected inFlight:\(up.probe.inFlight != nil) missed:\(up.probe.missedOnce)"
        case .waiting(let wait): return "waiting " + kind(wait.problem) + " retry:\(wait.retryAt != nil)"
        case .paused(let pause): return "paused " + kind(pause.problem)
        case .needsKeychainPermission(let wait): return "needsKeychainPermission \(wait.problem) \(wait.then)"
        case .blocked(let blocked): return "blocked " + kind(blocked.problem)
        case .asleep(let asleep): return "asleep " + sanitize("\(asleep.holding.map { "\($0)" } ?? "-")")
        }
    }

    static func credential(_ credential: Credential) -> String {
        switch credential {
        case .notRead: return "notRead"
        case .held: return "held"
        case .unavailable(let problem): return "unavailable \(problem)"
        }
    }

    static func kind(_ problem: Problem?) -> String { problem.map { sanitize("\($0)") } ?? "-" }

    /// The text with clock times, dates, identities and counters removed, so that it names a kind.
    static func sanitize(_ text: String) -> String {
        // Most texts hold no number, and a regular expression is the slowest step of the exploration.
        guard text.contains(where: { $0.isNumber || $0 == "#" }) else { return text }
        let result = NSMutableString(string: text)
        for (expression, replacement) in removals {
            expression.replaceMatches(in: result, range: NSRange(location: 0, length: result.length), withTemplate: replacement)
        }
        return result as String
    }

    /// Dates, clock times, identities and counters, each with what replaces it, compiled once.
    private static let removals: [(NSRegularExpression, String)] = [
        (#"\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} \+\d{4}"#, "<date>"),
        (#"\b\d{1,2}:\d{2}(:\d{2})?\b"#, "<time>"),
        (#"#\d+"#, "#"),
        (#"value: \d+"#, "value"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
}

extension TransportPhase {
    var kind: String {
        switch self {
        case .stopped: return "stopped"
        case .starting: return "starting"
        case .connected: return "connected"
        case .reconnecting: return "reconnecting"
        case .stopping: return "stopping"
        case .loggingOut: return "loggingOut"
        }
    }
}

extension SessionStatus {
    var kind: String {
        switch self {
        case .none: return "none"
        case .held: return "held"
        case .ended: return "ended"
        }
    }
}

/// One control the status view's action row offers, as the person sees it: its title, what kind of event it sends
/// and the event itself when it reaches the machine.
struct ExploredControl: Equatable {
    enum Kind: Equatable {
        case connect, end, retry, emailCode, renew, replace, enterCode
        /// A fix that opens a setting, a page or a macOS dialog outside the machine.
        case outside(Fix)
    }

    let title: String
    let kind: Kind
    /// The event the control sends to the machine, nil when it opens something outside it.
    let event: Event?

    /// The controls of `display`'s action row, left to right, with the readiness that Connect needs given.
    static func offered(_ display: Display) -> [ExploredControl] {
        let row = StatusSnapshot(display: display).actionRow
        return (row.leading + (row.trailing.map { [$0] } ?? [])).map { button in
            switch button.command {
            case .act(.connect): return ExploredControl(title: button.title, kind: .connect, event: .connect(.saved))
            case .act(.end): return ExploredControl(title: button.title, kind: .end, event: .disconnect(.saved))
            case .act(.retryNow), .act(.signInAgain):
                return ExploredControl(title: button.title, kind: .retry, event: .retryNow)
            case .act(.sendCodeByEmail):
                return ExploredControl(title: button.title, kind: .emailCode, event: .sendCodeByEmail)
            case .act(.renewSession(let times)):
                return ExploredControl(title: button.title, kind: .renew, event: .renewSession(times))
            case .act(.replaceOtherSession(let id)):
                return ExploredControl(title: button.title, kind: .replace, event: .replaceOtherSession(id))
            case .act(.enterCode(let prompt)):
                return ExploredControl(title: button.title, kind: .enterCode, event: .submitCode(prompt, SMSCode("123456")!))
            case .fix(let fix), .readinessFix(_, let fix):
                return ExploredControl(title: button.title, kind: .outside(fix), event: nil)
            default:
                return ExploredControl(title: button.title, kind: .outside(.account), event: nil)
            }
        }
    }
}

// MARK: Who moves a state forward

extension StateExplorer {
    /// How far a state is along the way to what the person asked for, so that "progress" has one meaning: a move to
    /// a higher rank. A requested connection ranks by its phase toward Connected. Every state that waits on a
    /// problem ranks 0, so leaving one for the next attempt is progress. Disconnecting ranks below Off, and a choice
    /// that could not be saved ranks 0, because the stop does not save it.
    static func rank(_ machine: Machine) -> Int {
        switch machine.connection {
        case .off(let off): return off.problem == nil ? 100 : 0
        case .disconnecting(let stopping): return stopping.choiceProblem == nil ? 50 : 0
        case .requested(let request):
            switch request.phase {
            case .waiting, .paused, .blocked, .needsKeychainPermission, .asleep: return 0
            case .closingSession: return 1
            case .observing: return 2
            case .checkingPath: return 3
            case .readingPassword(let read): return read.keeping == nil ? 4 : 12
            case .signingIn(let signIn):
                switch signIn.step {
                case .started: return 5
                case .requestingSMS: return 6
                case .awaitingCode: return 7
                case .awaitingConsent: return 8
                case .finishing: return 9
                }
            case .recovering: return 9
            case .startingTunnel: return 10
            case .verifying: return 11
            case .connected: return 12
            }
        }
    }

    /// Whether an event the exploration applies can happen by itself in this state, as the real worker and helper
    /// behave. The exploration over-approximates on purpose: it offers every worker message and helper status
    /// everywhere. A cause that is not the person's counts only when the real component can send it here.
    static func plausible(_ event: Event, in machine: Machine) -> Bool {
        switch event {
        case .worker(_, let message):
            guard case .signingIn(let signIn)? = machine.requestedPhase else { return true }
            // Only the automatic SMS code reads Messages: a typed delivery's worker never says that Messages
            // supplies the code, that it cannot, or that it did.
            if !signIn.delivery.readsMessages {
                switch message {
                case .codeRead: return false
                case .waitingForCode(let automatic, let unreadable, _) where automatic || unreadable != nil: return false
                default: break
                }
            }
            return plausible(message, after: signIn.step)
        case .helperReplied(_, .status(let status)):
            // An incompatible helper answers in this app's version only after a reinstall, which is the person's.
            if case .incompatible = machine.helper.compatibility { return false }
            // A failure the helper reports clears only with a stop, except cleanup it retries by itself.
            guard status.network == .clean, let condition = machine.helper.status?.network else { return true }
            if condition.clearsByItself || condition == .clean { return true }
            switch machine.connection {
            case .disconnecting(let stopping): return stopping.stop != nil
            case .requested(let request):
                if case .blocked = request.phase { return false }
                return true
            case .off: return true
            }
        default:
            return true
        }
    }

    /// The worker's messages in each step: the SMS request before a code wait, a code read only while Messages is
    /// read, a changed reason only while reading can resume, and a session only after a code or a consent.
    static func plausible(_ message: WorkerMessage, after step: SignInStep) -> Bool {
        switch (step, message) {
        case (.started, .requestingCode), (.started, .failed): return true
        case (.requestingSMS, .waitingForCode), (.requestingSMS, .failed): return true
        case (.awaitingCode(let wait), .codeRead): return !isManual(wait.entry)
        case (.awaitingCode(let wait), .waitingForCode(let automatic, _, _)):
            switch wait.entry {
            case .automatic: return !automatic
            case .manual(let reason?): return reason != .noSender && automatic
            case .manual(nil): return false
            }
        case (.awaitingCode, .failed): return true
        case (.awaitingConsent, .failed(.consentExpired)): return true
        case (.finishing, .session), (.finishing, .consentNeeded), (.finishing, .failed), (.finishing, .invalidSession):
            return true
        default: return false
        }
    }

    private static func isManual(_ entry: CodeEntry) -> Bool {
        if case .manual = entry { return true }
        return false
    }

    /// The causes that are not the person's and move `state` on by the phase's own work: a timer, the path check,
    /// the sign-in worker, KAIST's check or a helper status, to any other state. A helper that stops answering,
    /// sleep and a network change are not a way forward.
    static func automaticMoves(_ state: ExploredState) -> Set<String> {
        var found: Set<String> = []
        let key = key(state)
        for step in steps(state) {
            let cause = StateDiagram.label(step.cause)
            guard StateDiagram.automatic.contains(cause), !["sleep", "wake", "network change"].contains(cause),
                  plausible(step.event, in: state.machine) else { continue }
            if case .helperReplied(_, let reply) = step.event, reply == .unanswered || reply == .incompatible(found: nil) { continue }
            for next in apply(step, to: state) where Self.key(next) != key { found.insert(cause) }
        }
        // Asleep moves on at wake, which is the Mac's.
        if case .asleep? = state.machine.requestedPhase { found.insert("wake") }
        return found
    }

    /// The causes that are not the person's and lead from `state` to a higher rank, by the diagram's names.
    static func automaticProgress(_ state: ExploredState) -> Set<String> {
        let from = rank(state.machine)
        var found: Set<String> = []
        for step in steps(state) {
            let cause = StateDiagram.label(step.cause)
            guard StateDiagram.automatic.contains(cause), plausible(step.event, in: state.machine) else { continue }
            for next in apply(step, to: state) where rank(next.machine) > from { found.insert(cause) }
        }
        return found
    }
}
