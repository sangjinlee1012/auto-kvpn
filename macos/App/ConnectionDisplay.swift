// What the person and the command see of the connection machine: the state, the sentence, the problem with its
// fix, the deadline and the controls. `Display` is a pure function of the machine and owns each of these fields
// once, so the icon, the panel, Settings, notifications and `status --json` cannot disagree.
import Foundation

/// The connection as the icon, the panel and `status --json` show it. Derived, never stored.
enum Connection: String, Codable {
    /// No connection requested.
    case off
    /// Requested and on the way: checking the network, signing in, starting or rebuilding the tunnel.
    case connecting
    /// The same progress while a renewal replaces the session, at expiry or on request.
    case renewing
    /// Something stops the connection, and Auto KVPN or the helper keeps acting on it: Auto KVPN alone, or Auto KVPN
    /// or the person (`Mover`).
    case waiting
    /// Requested, and only the person can move it on. The panel offers the fix.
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

/// Who moves the connection forward from the state it is in. The one classification the headline, its color, the
/// shield, the history, notifications and `status --json` derive from. A state's kind is what the reachable
/// states show: `ReachableStatesTests` checks each against the causes that leave it.
enum Mover: Equatable {
    /// Nothing is to move: Connected, or Off with nothing to fix.
    case settled
    /// Auto KVPN, the helper, KAIST or the Mac move it on by themselves. The person can at most hurry it, with Retry
    /// Now or a typed code.
    case app
    /// It may move on by itself, and the person can do something that helps or may become necessary. The headline
    /// names what is awaited.
    case appOrPerson(Awaited)
    /// Nothing moves without the person.
    case person(Need)

    /// What a state of the middle kind waits for, which its headline names instead of "Action required".
    enum Awaited: CaseIterable {
        case smsCode, helper, helperStop, networkSignIn, networkSettings, dns

        var headline: String {
            switch self {
            case .smsCode: return "Waiting for the SMS code"
            case .helper: return "Helper stopped"
            case .helperStop: return "Waiting for the helper"
            case .networkSignIn: return "Waiting for network sign-in"
            case .networkSettings: return "Waiting for network settings"
            case .dns: return "Waiting for DNS"
            }
        }
    }

    /// What only the person can do, which names the headline.
    enum Need: CaseIterable {
        /// The panel offers the action, such as a fix or Request New Code.
        case action
        /// No button can do it: the app and the helper must be installed again.
        case reinstall

        var headline: String {
            switch self {
            case .action: return "Action required"
            case .reinstall: return "Reinstall needed"
            }
        }
    }

    /// The value `status --json` reports in its `mover` field.
    var reported: String {
        switch self {
        case .settled: return "settled"
        case .app: return "app"
        case .appOrPerson: return "app-or-person"
        case .person: return "person"
        }
    }

    /// Whether the person is asked for something: the middle kind and only the person. A launch shows the window,
    /// and a quit that cannot be confirmed asks, for these.
    var asksPerson: Bool {
        switch self {
        case .settled, .app: return false
        case .appOrPerson, .person: return true
        }
    }
}

/// The control that ends what the person asked for, named by what ending costs. It is decided once, from the
/// machine, so that the panel, the Dock menu, Settings and every sentence that names it agree. Each sends the
/// same event, Disconnect, which `auto-kvpn disconnect` also sends and which keeps its name for scripts.
enum EndControl: CaseIterable {
    /// The helper holds a session, or may: ending logs it out, and the next Connect signs in with a new code.
    case disconnect
    /// The sign-in requested a verification code and has not finished: ending wastes that code.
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
    /// A session is held: quitting logs out, and the next Connect signs in with a new verification code.
    case disconnects
    /// A sign-in has requested or used a verification code and has not finished: quitting wastes that code.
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
        case .disconnects: return "Auto KVPN keeps KVPN connected only while it runs. The next Connect needs a new verification code. To keep the connection, close the window instead."
        case .cancelsSignIn: return "The verification code that was requested is not used. The next Connect requests a new one."
        case .nothing: return "Auto KVPN stays off until you open it again."
        }
    }
}

/// A control that acts on the connection. Each carries what the person saw, so a click acts only on that
///: the session to renew, the sign-in to continue, the code prompt to answer.
enum Action: Hashable {
    case connect
    /// The end control, which sends Disconnect whatever its name.
    case end(EndControl)
    case retryNow
    /// Send Code by Email: a new sign-in whose code KAIST sends by email, this once, where a text did not come.
    case sendCodeByEmail
    /// Retry Now after an expired or refused consent, which starts a new sign-in.
    case signInAgain
    case renewSession(SessionTimes)
    case replaceOtherSession(WorkID<SignInWork>)
    case enterCode(WorkID<PromptWork>)
    case compareRoutes
    /// Save of another account in Settings. Absent while a sign-in waits for its verification code.
    /// Save of the same account and Allow Keychain Access are always available, because they never start a
    /// sign-in.
    case changeAccount
}

/// Until when the person or Messages can still act.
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
    /// Who moves the connection forward, from which the headline, its color, the shield, the history and
    /// notifications derive.
    let mover: Mover
    /// The state's headline in the panel, the window's title and the shield's label, from the mover: the connection's
    /// title, "Disconnecting…" while the helper has not confirmed a stop, what the middle kind awaits, such as
    /// "Waiting for the SMS code", or what only the person can do, such as "Reinstall needed".
    let title: String
    /// Whether Retry Now starts a sign-in that requests an SMS code: from a pause, whose sign-in waits for the person
    /// so that no text is sent without a click, while no session is held, because a held session is resumed instead.
    private let requestsCode: Bool
    /// Whether the code the person may type now comes by email, which the code dialog says.
    let codeByEmail: Bool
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
    /// The Activity row of the renewal in progress, so that each renewal is announced once.
    let renewal: UUID?
    /// The next automatic attempt while Waiting.
    let retryAt: Date?
    /// The state of each path link: true works, false broken, missing when not known.
    let links: [PathLink: Bool]
    /// Whether a route comparison runs, and the feedback of the last request for one while it is current.
    let comparing: Bool
    let comparisonNote: Feedback?
    /// What ending the request would cost, whether or not the end control is offered now.
    private let held: EndControl?

    init(_ machine: Machine, at now: Date) {
        let mover = machine.mover
        held = EndControl(machine)
        let shown = Shown(machine, mover: mover, at: now)
        let actions = Self.actions(machine, shown, at: now)
        connection = shown.connection
        self.mover = mover
        switch mover {
        case .settled: title = shown.connection.title
        case .app:
            if case .disconnecting = machine.connection, shown.connection == .off { title = "Disconnecting…" }
            else { title = shown.connection.title }
        case .appOrPerson(let awaited): title = awaited.headline
        case .person(let need): title = need.headline
        }
        if case .paused? = machine.requestedPhase { requestsCode = EndControl(machine) == .stopTrying } else { requestsCode = false }
        if case .signingIn(let signIn)? = machine.requestedPhase { codeByEmail = signIn.delivery.byEmail } else { codeByEmail = false }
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

    /// What quitting ends, which names the quit control and its question, as the end control is named by its cost. It
    /// is what is held, also while a silent helper withholds the end control.
    var quit: QuitCost {
        switch held {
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

    /// Send Code by Email's name, or nil when it is not offered.
    var emailCodeTitle: String? { actions.contains(.sendCodeByEmail) ? "Send Code by Email" : nil }

    /// Why Save of another account is disabled while a sign-in waits for its verification code, with the end control
    /// that would let it through. Nil while another account can be saved.
    var accountChangeRefusal: String? {
        guard !actions.contains(.changeAccount) else { return nil }
        let end = self.end.map { ", or choose \($0.title) first" } ?? ""
        return "A sign-in is waiting for its verification code. Save the new account after it finishes\(end)."
    }

    /// The code prompt the person may answer.
    var codePrompt: WorkID<PromptWork>? {
        for case .enterCode(let prompt) in actions { return prompt }
        return nil
    }

    /// Until when a typed code is accepted, as the code dialog says it: "Enter by 14:32:10".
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
        case .fullDiskAccess, .messages, .account, .signInPage, .networkSettings, .restartHelper, .reinstall,
             .allowNotifications, .notificationSettings, .allowKeychainAccess:
            return nil
        }
    }

    private static func isControl(_ fix: Fix) -> Bool {
        switch fix {
        case .enterCode, .replaceSession, .restartReplacement: return true
        case .fullDiskAccess, .messages, .account, .signInPage, .networkSettings, .restartHelper, .reinstall,
             .allowNotifications, .notificationSettings, .allowKeychainAccess:
            return false
        }
    }
}

/// The state, sentence and problem before the controls are added. The connection of a problem follows from
/// `Machine.mover`, its one owner.
private struct Shown {
    var connection: Connection
    var sentence: String
    var problem: Problem?
    var warning: String?

    /// A problem with its own sentence. Its connection is decided from the mover afterwards.
    init(_ problem: Problem) {
        self.init(.waiting, problem.sentence, problem)
    }

    init(_ connection: Connection, _ sentence: String, _ problem: Problem? = nil) {
        self.connection = connection
        self.sentence = sentence
        self.problem = problem
    }

    init(_ machine: Machine, mover: Mover, at now: Date) {
        switch machine.connection {
        case .off(let off):
            if let problem = off.problem { self.init(problem); return }
            if let problem = machine.helper.problem { self.init(problem); return }
            self.init(.off, "Disconnected.")
        case .disconnecting(let stopping):
            self.init(disconnecting: stopping, machine)
        case .requested(let request):
            self.init(request, machine, at: now)
            // Progress during a renewal is Renewing, so it reads as the planned interruption it is.
            if connection == .connecting, request.renewal != nil { connection = .renewing }
        }
        // The connection `status --json` reports keeps its values: the middle kind reads as waiting, and only the
        // person as needs-you.
        switch mover {
        case .person: connection = .actionRequired
        case .appOrPerson: connection = .waiting
        case .settled, .app: break
        }
    }

    private init(disconnecting stopping: Disconnecting, _ machine: Machine) {
        if let problem = stopping.choiceProblem { self.init(problem); return }
        // A stop in flight clears a failure the helper reports, so only its answer says whether one remains.
        if let failure = Machine.unfinishedStop(stopping, machine.helper) {
            self.init(failure.sentence, .network(failure))
            return
        }
        if let problem = machine.helper.problem {
            self.init(.waiting, "It is not known whether the tunnel stopped. " + problem.sentence, problem)
            return
        }
        if let refusal = stopping.refused {
            self.init(Problem.helperRefused(refusal))
            return
        }
        self.init(.off, "Waiting for the system helper to confirm that the tunnel stopped and the session logged out.")
    }

    private init(_ sentence: String, _ problem: Problem) { self.init(.waiting, sentence, problem) }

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
                self.init(.connecting, "Waiting for the SMS code from KAIST. Auto KVPN reads it by itself when it reaches "
                          + "this Mac, usually within \(Int(SignIn.textExpected)) s. You can also type it.")
            case .finishing(after: .code), .finishing(after: .lateTextTyped): self.init(.connecting, "Verifying the code.")
            case .finishing(after: .consent):
                self.init(.connecting, "Finishing the verified sign-in and replacing the other session. No new code is needed.")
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
            self.init(pause.problem)
        case .needsKeychainPermission(let wait):
            self.init(Problem.keychain(wait.problem))
        case .blocked(let blocked):
            self.init(blocked.problem)
        case .asleep:
            self.init(.asleep)
        }
    }

    /// A Keychain warning on a working tunnel stays Connected, with the renewal it stops, the warning and its fix: the
    /// next renewal reads the password and would stop for the person, possibly at night.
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
    /// The controls that can act now, from the machine alone.
    fileprivate static func actions(_ machine: Machine, _ shown: Shown, at now: Date) -> Set<Action> {
        var actions = Set<Action>()
        var phase: Phase?
        // A helper that does not answer, or speaks another version, can neither start, stop nor renew a tunnel, so
        // the controls that need it are not offered. Its restart, the reinstall steps and Retry Now remain.
        let helperWorks = machine.helper.problem == nil
        // Disconnect offered again while nothing is requested saves the choice, which needs no helper.
        var requested = false
        if case .requested = machine.connection { requested = true }
        if helperWorks || !requested, let end = EndControl(machine) { actions.insert(.end(end)) }
        // Connect chosen again after its choice could not be saved saves it, which needs no helper.
        let connectSaves = shown.problem == .choiceNotSaved(.connect)
        switch machine.connection {
        case .off:
            if helperWorks || connectSaves { actions.insert(.connect) }
        case .disconnecting(let stopping):
            // A new request is always possible, and the machine decides from the helper's next status.
            if helperWorks || connectSaves { actions.insert(.connect) }
            // When the helper did not finish the stop, Retry Now sends it again, as the helper's sentence asks.
            if stopping.stop == nil, machine.mover != .app, let problem = shown.problem,
               problem != stopping.choiceProblem {
                actions.insert(.retryNow)
            }
        case .requested(let request):
            phase = request.phase
            if helperWorks, case .connected = request.phase, machine.environment.awake, request.renewal == nil,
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
                // A code can be typed during the whole wait, also while Messages is read.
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
        if machine.offersEmailCode(at: now) { actions.insert(.sendCodeByEmail) }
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

extension NetworkCondition {
    /// Whether the helper clears this condition by itself: cleanup it retries. Any other failure clears only with a
    /// stop.
    var clearsByItself: Bool {
        if case .cleanupPending(let failure) = self { return failure.retryable }
        return false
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
    /// Who moves the connection forward from the state it is in: the one owner of the classification (`Mover`).
    var mover: Mover {
        switch connection {
        case .off(let off):
            if off.problem != nil { return .person(.action) }
            return helper.problem?.mover ?? .settled
        case .disconnecting(let stopping):
            if stopping.choiceProblem != nil { return .person(.action) }
            // Cleanup the helper retries by itself ends by itself. Any other failure needs Retry Now's stop.
            if let failure = Self.unfinishedStop(stopping, helper) {
                if case .cleanupPending? = helper.status?.network, failure.retryable { return .app }
                return .person(.action)
            }
            if let problem = helper.problem { return problem.mover }
            // The next status shows what still runs, and the stop is sent again by itself (`stopIfRunning`).
            if stopping.refused != nil { return .appOrPerson(.helperStop) }
            return .app
        case .requested(let request):
            switch request.phase {
            case .connected: return .settled
            // A requested renewal keeps its working tunnel while the password is read.
            case .readingPassword(let read) where read.keeping != nil: return .settled
            // A pause and a refused Keychain read wait for the person whatever the cause, so no text is sent
            // without a click.
            case .paused(let pause):
                if case .person(let need) = pause.problem.mover { return .person(need) }
                return .person(.action)
            case .needsKeychainPermission: return .person(.action)
            case .blocked(let blocked):
                switch blocked.problem {
                // The helper answered since, so its next status decides by itself.
                case .helperUnanswered where helper.problem == nil: return .app
                case .helperIncompatible where helper.problem == nil: return .app
                // Cleanup the helper retries by itself ends the block when it is clean.
                case .network where helper.status?.network.clearsByItself == true: return .app
                default: return blocked.problem.mover
                }
            // A wait or a recheck is Auto KVPN's next attempt. A failure only the person fixes waits here only after
            // Retry Now sent its stop, which the helper then answers.
            case .waiting, .checkingPath:
                guard let problem = request.phase.problem else { return .app }
                if case .person = problem.mover { return .app }
                return problem.mover
            case .signingIn(let signIn): return signIn.problem?.mover ?? .app
            case .observing, .recovering, .closingSession, .startingTunnel, .verifying, .asleep, .readingPassword: return .app
            }
        }
    }

    /// The network failure a Disconnect left with the helper, while no stop is in flight to clear it.
    static func unfinishedStop(_ stopping: Disconnecting, _ helper: HelperLink) -> NetworkFailure? {
        guard stopping.stop == nil else { return nil }
        return helper.status?.network.failure
    }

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
