// What the person and the command see of the connection machine: the state, the sentence, the problem with its
// fix, the deadline and the controls. `Display` is a pure function of the machine and owns each of these fields
// once, so the icon, the panel, Settings, notifications and `status --json` cannot disagree (PRG-3, STA-3).
import Foundation

/// The connection as the icon, the panel and `status --json` show it. Derived, never stored.
enum Connection: String, Codable {
    /// No connection requested.
    case off
    /// Requested and on the way: checking the network, signing in, starting or rebuilding the tunnel.
    case connecting
    /// The same progress while a renewal replaces the session, at expiry or on request (RNW-2).
    case renewing
    /// Recovery is pending. Auto KVPN keeps trying without requiring a user action.
    case waiting
    /// Requested, and only the person can fix what stops it. The panel offers the fix.
    case actionRequired = "needs-you"
    case connected

    var title: String {
        switch self {
        case .off: return "Off"
        case .connecting: return "Connecting"
        case .renewing: return "Renewing"
        case .waiting: return "Waiting"
        case .actionRequired: return "Action required"
        case .connected: return "Connected"
        }
    }
}

/// The control that ends what the person asked for, named by what ending costs. It is decided once, from the
/// machine, so that the panel, the Dock menu, Settings and every sentence that names it agree (STA-3). Each sends the
/// same event, Disconnect, which `auto-kvpn disconnect` also sends and which keeps its name for scripts.
enum EndControl: CaseIterable {
    /// The helper holds a session, or may: ending logs it out, and the next Connect signs in with a new SMS code.
    case disconnect
    /// The sign-in requested an SMS code and has not finished: ending wastes that code.
    case cancelSignIn
    /// KAIST asks whether to replace another session of this account: ending declines and keeps that session.
    case keepOtherSession
    /// Nothing is held or requested from KAIST yet: ending stops the attempts and costs nothing.
    case stopTrying

    var title: String {
        switch self {
        case .disconnect: return "Disconnect"
        case .cancelSignIn: return "Cancel Sign-in"
        case .keepOtherSession: return "Keep Other Session"
        case .stopTrying: return "Stop Trying"
        }
    }

    /// The end control `machine` offers, by what is held and outstanding. Nil while nothing is requested, except
    /// that a Disconnect whose choice could not be saved is offered again, as its sentence asks.
    init?(_ machine: Machine) {
        switch machine.connection {
        case .off(let off):
            guard off.problem == .choiceNotSaved(.disconnect) else { return nil }
            self = .disconnect
        case .disconnecting(let stopping):
            guard stopping.choiceProblem == .choiceNotSaved(.disconnect) else { return nil }
            self = .disconnect
        case .requested(let request):
            switch request.phase {
            case .signingIn(let signIn) where signIn.smsRequested:
                if case .awaitingConsent = signIn.step { self = .keepOtherSession } else { self = .cancelSignIn }
            // The helper is already stopping and logging out the previous session, so ending adds nothing to pay.
            case .closingSession:
                self = .stopTrying
            case .recovering, .startingTunnel, .verifying, .connected:
                self = .disconnect
            case .readingPassword(let read) where read.keeping != nil:
                self = .disconnect
            default:
                // Before the helper's first status, a session may be held, as after launch or wake. A transport that
                // is stopping without a session is already logging out.
                guard let status = machine.helper.status else { self = .disconnect; return }
                self = status.transport.runs || status.session.heldTimes != nil ? .disconnect : .stopTrying
            }
        }
    }
}

/// What quitting the app costs, decided from the end control, so the footer's quit control, the question it asks
/// and the Dock's Quit say the same thing.
enum QuitCost: CaseIterable {
    /// A session is held: quitting logs out, and the next Connect signs in with a new SMS code.
    case disconnects
    /// A sign-in has requested or used an SMS code and has not finished: quitting wastes that code.
    case cancelsSignIn
    /// Nothing is held or requested: quitting costs nothing.
    case nothing

    /// The quit control's name.
    var title: String {
        switch self {
        case .disconnects: return "Quit and Disconnect"
        case .cancelsSignIn: return "Quit and Cancel Sign-in"
        case .nothing: return "Quit"
        }
    }

    /// The question asked before quitting.
    var question: String {
        switch self {
        case .disconnects: return "Quit Auto KVPN and disconnect KVPN?"
        case .cancelsSignIn: return "Quit Auto KVPN and cancel the sign-in?"
        case .nothing: return "Quit Auto KVPN?"
        }
    }

    /// What the question explains.
    var explanation: String {
        switch self {
        case .disconnects: return "Auto KVPN keeps KVPN connected only while it runs. The next Connect needs a new SMS code. To keep the connection, close the window instead."
        case .cancelsSignIn: return "The SMS code that was requested is not used. The next Connect requests a new one."
        case .nothing: return "Auto KVPN stays off until you open it again."
        }
    }
}

/// A control that acts on the connection. Each carries what the person saw, so a click acts only on that
/// (STA-3): the session to renew, the sign-in to continue, the code prompt to answer.
enum Action: Hashable {
    case connect
    /// The end control, which sends Disconnect whatever its name.
    case end(EndControl)
    case retryNow
    /// Retry Now after an expired or refused consent, which starts a new sign-in (SGN-7).
    case signInAgain
    case renewSession(SessionTimes)
    case replaceOtherSession(WorkID<SignInWork>)
    case enterCode(WorkID<PromptWork>)
    case compareRoutes
    /// Save of another account in Settings. Absent while a sign-in waits for its SMS code (SGN-4).
    /// Save of the same account and Allow Keychain Access are always available, because they never start a
    /// sign-in.
    case changeAccount
}

/// Until when the person or Messages can still act (SGN-6, SGN-7, SGN-9).
struct Deadline: Equatable {
    enum Kind: Equatable {
        /// Messages is to supply the code.
        case automaticCode
        /// The person is to type the code.
        case typedCode
        /// The person is to confirm replacing another session.
        case consent
    }

    let kind: Kind
    let date: Date

    /// "Enter by 14:32:10", "Waiting for the KVPN text until 14:32:10" or "Confirm by 14:32:10".
    func title(relativeTo now: Date) -> String {
        let time = ReadingFormat.time(date, relativeTo: now, seconds: true)
        switch kind {
        case .automaticCode: return "Waiting for the KVPN text until \(time)"
        case .typedCode: return "Enter by \(time)"
        case .consent: return "Confirm by \(time)"
        }
    }

    /// The title with the time left, as the panel shows it while it counts down.
    func countdown(at now: Date) -> String {
        guard date > now else {
            return kind == .consent ? "Confirmation expired. Closing this sign-in…" : "The code deadline passed. Closing this sign-in…"
        }
        return title(relativeTo: now) + " · \(ReadingFormat.countdown(date.timeIntervalSince(now))) left"
    }
}

/// Everything the panel, the menu, Settings, notifications and the command show for one machine at one time.
struct Display: Equatable {
    let connection: Connection
    /// The state's headline in the panel, the window's title and the shield's label: the connection's title, or
    /// "Disconnecting…" while the helper has not confirmed a stop and nothing needs the person.
    let title: String
    /// Whether Retry Now starts a sign-in that requests an SMS code: from a pause, whose sign-in waits for the person
    /// so that no text is sent without a click, while no session is held, because a held session is resumed instead.
    private let requestsCode: Bool
    let problem: Problem?
    let sentence: String
    /// The one action the panel offers for the problem. A control of the machine (Enter Code, Replace Other
    /// Session, Sign In Again) is offered only while its action is available.
    let fix: Fix?
    let deadline: Deadline?
    /// What a working connection will need before it can renew, shown where the connection's state is, such as
    /// "The renewal at 07:11 needs Keychain access." Nil when nothing is needed.
    let warning: String?
    /// The controls that can act now. The panel, the menu and Settings enable a control only from here.
    let actions: Set<Action>
    /// The Activity row of the renewal in progress, so that each renewal is announced once (RNW-2).
    let renewal: UUID?
    /// The next automatic attempt while Waiting.
    let retryAt: Date?
    /// The state of each path link: true works, false broken, missing when not known.
    let links: [PathLink: Bool]
    /// Whether a route comparison runs, and the feedback of the last request for one while it is current.
    let comparing: Bool
    let comparisonNote: Feedback?

    init(_ machine: Machine, at now: Date) {
        let shown = Shown(machine, at: now)
        let actions = Self.actions(machine, shown, at: now)
        connection = shown.connection
        if case .disconnecting = machine.connection, shown.connection == .off { title = "Disconnecting…" }
        else { title = shown.connection.title }
        if case .paused? = machine.requestedPhase { requestsCode = EndControl(machine) == .stopTrying } else { requestsCode = false }
        problem = shown.problem
        sentence = shown.sentence
        warning = shown.warning
        self.actions = actions
        deadline = Self.deadline(machine)
        if case .requested(let request) = machine.connection { renewal = request.renewal?.row } else { renewal = nil }
        retryAt = shown.connection == .waiting ? Self.nextAttempt(machine) : nil
        links = Self.links(machine, problem: shown.problem)
        comparing = machine.comparison != nil
        comparisonNote = machine.comparisonNotice.flatMap { notice in
            let text: String
            switch notice.kind {
            case .notConnected: text = "Connect before comparing the two routes."
            case .connectionChanged: text = "The connection changed. Compare again after it reconnects."
            }
            let feedback = Feedback(text: text, since: notice.since)
            return feedback.isCurrent(at: now) ? feedback : nil
        }
        // A fix that is a control of the machine is offered only while that control can act.
        fix = shown.problem?.fix.flatMap { fix in Self.isControl(fix) && Self.action(for: fix, in: actions) == nil ? nil : fix }
    }

    // MARK: Reading the actions

    /// What quitting ends, which names the quit control and its question, as the end control is named by its cost.
    var quit: QuitCost {
        switch end {
        case .disconnect?: return .disconnects
        // At KAIST's question about another session the SMS code is already used, so quitting loses that sign-in.
        case .cancelSignIn?, .keepOtherSession?: return .cancelsSignIn
        case .stopTrying?, nil: return .nothing
        }
    }

    /// The end control the state offers, named by what ending costs.
    var end: EndControl? {
        for case .end(let control) in actions { return control }
        return nil
    }

    /// Whether Connect is offered, where `ready` says whether the helper and the password are ready. The panel, the
    /// Dock menu and Setup's footer offer it by this one rule.
    func offersConnect(ready: Bool) -> Bool { actions.contains(.connect) && ready }

    /// Retry Now's name, which says what the click does: "Request New Code" when it starts a sign-in that requests an
    /// SMS code, which invalidates an earlier one, as from a pause with no session held, and "Retry Now" when it tries
    /// the failed step again. Nil when Retry Now is not offered.
    var retryTitle: String? {
        guard actions.contains(.retryNow) else { return nil }
        return requestsCode ? "Request New Code" : "Retry Now"
    }

    /// Why Save of another account is disabled while a sign-in waits for its SMS code (SGN-4), with the end control
    /// that would let it through. Nil while another account can be saved.
    var accountChangeRefusal: String? {
        guard !actions.contains(.changeAccount) else { return nil }
        let end = self.end.map { ", or choose \($0.title) first" } ?? ""
        return "A sign-in is waiting for its SMS code. Save the new account after it finishes\(end)."
    }

    /// The code prompt the person may answer.
    var codePrompt: WorkID<PromptWork>? {
        for case .enterCode(let prompt) in actions { return prompt }
        return nil
    }

    /// Until when a typed code is accepted, as the code dialog says it: "Enter by 14:32:10" (SGN-6).
    var codeDeadline: Deadline? {
        guard codePrompt != nil, let deadline, deadline.kind != .consent else { return nil }
        return Deadline(kind: .typedCode, date: deadline.date)
    }

    /// The verified sign-in Replace Other Session continues.
    var consentSignIn: WorkID<SignInWork>? {
        for case .replaceOtherSession(let signIn) in actions { return signIn }
        return nil
    }

    /// The session Renew Session… replaces.
    var renewableSession: SessionTimes? {
        for case .renewSession(let times) in actions { return times }
        return nil
    }

    /// The action of a fix that is a control of the machine, or nil for a fix that opens a setting or a page.
    func action(for fix: Fix) -> Action? { Self.action(for: fix, in: actions) }

    private static func action(for fix: Fix, in actions: Set<Action>) -> Action? {
        switch fix {
        case .enterCode: return actions.first { if case .enterCode = $0 { return true }; return false }
        case .replaceSession: return actions.first { if case .replaceOtherSession = $0 { return true }; return false }
        case .restartReplacement: return actions.contains(.signInAgain) ? .signInAgain : nil
        case .fullDiskAccess, .messages, .account, .signInPage, .networkSettings, .repairHelper, .reinstall,
             .allowNotifications, .notificationSettings, .allowKeychainAccess:
            return nil
        }
    }

    private static func isControl(_ fix: Fix) -> Bool {
        switch fix {
        case .enterCode, .replaceSession, .restartReplacement: return true
        case .fullDiskAccess, .messages, .account, .signInPage, .networkSettings, .repairHelper, .reinstall,
             .allowNotifications, .notificationSettings, .allowKeychainAccess:
            return false
        }
    }
}

/// The state, sentence and problem before the controls are added.
private struct Shown {
    var connection: Connection
    var sentence: String
    var problem: Problem?
    var warning: String?

    /// A problem with its own sentence: Action required when only the person can continue, else Waiting.
    init(_ problem: Problem) {
        self.init(problem.needsPerson ? .actionRequired : .waiting, problem.sentence, problem)
    }

    init(_ connection: Connection, _ sentence: String, _ problem: Problem? = nil) {
        self.connection = connection
        self.sentence = sentence
        self.problem = problem
    }

    init(_ machine: Machine, at now: Date) {
        switch machine.connection {
        case .off(let off):
            guard let problem = off.problem else { self.init(.off, "Disconnected."); return }
            self.init(.actionRequired, problem.sentence, problem)
        case .disconnecting(let stopping):
            self.init(disconnecting: stopping, machine)
        case .requested(let request):
            self.init(request, machine, at: now)
            // Progress during a renewal is Renewing, so it reads as the planned interruption it is (RNW-2).
            if connection == .connecting, request.renewal != nil { connection = .renewing }
        }
    }

    private init(disconnecting stopping: Disconnecting, _ machine: Machine) {
        if let problem = stopping.choiceProblem { self.init(.actionRequired, problem.sentence, problem); return }
        // A stop in flight clears a failure the helper reports, so only its answer says whether one remains.
        if stopping.stop == nil, let condition = machine.helper.status?.network, let failure = condition.failure {
            // The helper retries cleanup by itself, also after Disconnect.
            var automatic = false
            if case .cleanupPending = condition { automatic = failure.retryable }
            self.init(automatic ? .waiting : .actionRequired, failure.sentence, .network(failure))
            return
        }
        if let problem = machine.helper.problem {
            if case .helperIncompatible = problem {
                self.init(.actionRequired, "The app and system helper are incompatible, so shutdown cannot be confirmed. "
                          + "Run the installer to update both together.", problem)
            } else {
                self.init(.actionRequired, "The system helper does not answer, so it is not known whether the tunnel stopped.", problem)
            }
            return
        }
        if let refusal = stopping.refused {
            self.init(.actionRequired, Problem.helperRefused(refusal).sentence, .helperRefused(refusal))
            return
        }
        self.init(.off, "Waiting for the system helper to confirm that the tunnel stopped and the session logged out.")
    }

    private init(_ request: Requested, _ machine: Machine, at now: Date) {
        switch request.phase {
        case .observing:
            self.init(.connecting, "Checking the network.")
        case .checkingPath(let check):
            if let problem = check.rechecking { self.init(problem) } else { self.init(.connecting, "Checking the network.") }
        case .readingPassword(let read):
            // A requested renewal keeps its working tunnel while the password is read.
            if read.keeping != nil { self.init(connected: request, machine, at: now) }
            else { self.init(.connecting, "Signing in to KAIST.") }
        case .recovering(let recovery):
            switch recovery.cause {
            case .networkChanged: self.init(.connecting, "Rebuilding the tunnel over the current network.")
            case .kaistSilent:
                self.init(.connecting, "KAIST did not answer through the tunnel twice in a row. Rebuilding it.", .kaistSilent)
            case .transportInterrupted: self.init(.connecting, "VPN transport interrupted.")
            case .transportStarting: self.init(.connecting, "Starting VPN transport.")
            case .heldSession: self.init(.connecting, "Restoring the existing VPN session.")
            }
        case .closingSession:
            self.init(.connecting, "Closing the previous session before signing in.")
        case .signingIn(let signIn):
            // `SignIn.problem` decides which step shows a problem. The steps without one show their progress.
            if let problem = signIn.problem { self.init(problem); return }
            switch signIn.step {
            case .awaitingCode:
                self.init(.connecting, "Waiting for the KVPN text. You may need to confirm an existing session next.")
            case .finishing(after: .code): self.init(.connecting, "Verifying the SMS code.")
            case .finishing(after: .consent):
                self.init(.connecting, "Finishing the verified sign-in and replacing the other session. No new SMS is needed.")
            case .started, .requestingSMS, .awaitingConsent: self.init(.connecting, "Signing in to KAIST.")
            }
        case .startingTunnel:
            self.init(.connecting, "Starting the tunnel.")
        case .verifying:
            self.init(.connecting, "Tunnel configured. Checking KAIST through it.")
        case .connected:
            self.init(connected: request, machine, at: now)
        case .waiting(let wait):
            self.init(wait.problem)
        case .paused(let pause):
            self.init(.actionRequired, pause.problem.sentence, pause.problem)
        case .needsKeychainPermission(let wait):
            let problem = Problem.keychain(wait.problem)
            self.init(.actionRequired, problem.sentence, problem)
        case .blocked(let blocked):
            self.init(blocked.problem)
        case .asleep:
            self.init(.asleep)
        }
    }

    /// A Keychain warning on a working tunnel stays Connected, with the renewal it stops, the warning and its fix: the
    /// next renewal reads the password and would stop for the person, possibly at night (INS-4).
    private init(connected request: Requested, _ machine: Machine, at now: Date) {
        var sentence = "Connected."
        let expiry = machine.helper.status?.session.times?.expiresAt
        if let expiry {
            sentence += expiry > now ? " Renews at \(Self.clock.string(from: expiry))."
                : " Session expiry reached. Auto KVPN signs in again when KAIST closes it."
        }
        guard case .unavailable(let keychain) = request.credential else { self.init(.connected, sentence); return }
        let problem = Problem.keychain(keychain)
        let renewal = expiry.map { $0 > now ? "The renewal at \(Self.clock.string(from: $0))" : "The renewal" } ?? "The next renewal"
        let warning = renewal + (keychain == .missing ? " needs the KAIST password." : " needs Keychain access.")
        self.init(.connected, sentence + " " + warning + " " + problem.sentence, problem)
        self.warning = warning
    }

    static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

extension Display {
    /// The controls that can act now, from the machine alone (STA-3).
    fileprivate static func actions(_ machine: Machine, _ shown: Shown, at now: Date) -> Set<Action> {
        var actions = Set<Action>()
        var phase: Phase?
        if let end = EndControl(machine) { actions.insert(.end(end)) }
        switch machine.connection {
        case .off:
            actions.insert(.connect)
        case .disconnecting(let stopping):
            // A new request is always possible, and the machine decides from the helper's next status.
            actions.insert(.connect)
            // When the helper did not finish the stop, Retry Now sends it again, as the helper's sentence asks.
            if stopping.stop == nil, shown.connection == .actionRequired, let problem = shown.problem,
               problem != stopping.choiceProblem {
                actions.insert(.retryNow)
            }
        case .requested(let request):
            phase = request.phase
            if case .connected = request.phase, machine.environment.awake, request.renewal == nil,
               case .held(let times)? = machine.helper.status?.session, !request.credential.isUnavailable {
                actions.insert(.renewSession(times))
            }
        }
        switch phase {
        // Needs Keychain permission offers Allow Keychain Access instead, because Retry Now would repeat the silent
        // read that macOS refused.
        case .waiting?, .paused?, .blocked?:
            // An expired or refused consent is retried by its own Sign In Again button.
            actions.insert(shown.problem?.fix == .restartReplacement ? .signInAgain : .retryNow)
        case .checkingPath(let check)? where check.rechecking != nil:
            actions.insert(.retryNow)
        case .signingIn(let signIn)?:
            switch signIn.step {
            case .awaitingCode(let wait):
                // A code can be typed during the whole wait, also while Messages is read (SGN-1).
                if now < wait.deadline { actions.insert(.enterCode(wait.prompt)) }
            case .awaitingConsent(let consent) where now < consent.deadline:
                actions.insert(.replaceOtherSession(signIn.id))
            default:
                break
            }
        case .connected?:
            if machine.comparison == nil { actions.insert(.compareRoutes) }
        default:
            break
        }
        if case .signingIn(let signIn)? = phase, signIn.smsRequested {} else { actions.insert(.changeAccount) }
        return actions
    }

    /// The code or consent deadline of the sign-in in progress.
    fileprivate static func deadline(_ machine: Machine) -> Deadline? {
        guard case .signingIn(let signIn)? = machine.requestedPhase else { return nil }
        switch signIn.step {
        case .awaitingCode(let wait):
            // Until the text is late, the deadline is the one Messages works to. Then the person is to type.
            if wait.entry == .automatic(late: false) { return Deadline(kind: .automaticCode, date: wait.deadline) }
            return Deadline(kind: .typedCode, date: wait.deadline)
        case .awaitingConsent(let consent):
            return Deadline(kind: .consent, date: consent.deadline)
        default:
            return nil
        }
    }

    fileprivate static func nextAttempt(_ machine: Machine) -> Date? {
        switch machine.requestedPhase {
        case .waiting(let wait)?: return wait.retryAt
        case .recovering(let recovery)?: return recovery.retryAt
        default: return nil
        }
    }

    fileprivate static func links(_ machine: Machine, problem: Problem?) -> [PathLink: Bool] {
        var result: [PathLink: Bool] = [:]
        if let path = machine.environment.lastPath {
            result[.network] = path.network?.address != nil
            if let internet = path.internet {
                if case .reachable = internet { result[.internet] = true } else { result[.internet] = false }
            }
            if case .reachable? = path.server { result[.server] = true } else if path.server != nil { result[.server] = false }
        }
        if let tunnel = machine.tunnel, machine.environment.awake, machine.environment.network != .offline {
            result[.signIn] = true
            result[.tunnel] = true
            if tunnel.kaistAnswered { result[.kaist] = true }
        }
        // A consent question is a step of a working sign-in, not a broken link.
        var asksConsent = false
        if case .signingIn(let signIn)? = machine.requestedPhase, case .awaitingConsent = signIn.step { asksConsent = true }
        if let problem, !asksConsent { result[problem.link] = false }
        return result
    }
}

extension TransportPhase {
    /// Whether OpenConnect is starting, running or reconnecting, as opposed to stopped or stopping.
    var runs: Bool {
        switch self {
        case .starting, .connected, .reconnecting: return true
        case .stopped, .stopping, .loggingOut: return false
        }
    }
}

extension Credential {
    var isUnavailable: Bool {
        if case .unavailable = self { return true }
        return false
    }
}

extension Machine {
    /// The phase while a connection is requested.
    var requestedPhase: Phase? {
        guard case .requested(let request) = connection else { return nil }
        return request.phase
    }

    /// The configured tunnel while KAIST is being checked through it, or answers.
    var tunnel: (network: TunnelNetwork, kaistAnswered: Bool)? {
        switch requestedPhase {
        case .verifying(let verifying)?: return (verifying.network, false)
        case .connected(let up)?: return (up.network, true)
        case .readingPassword(let read)?: return read.keeping.map { ($0.network, true) }
        default: return nil
        }
    }

    /// Whether the tunnel counts as up for history: connected, or kept while a renewal reads its password.
    var tunnelUp: Bool { tunnel?.kaistAnswered == true }
}
