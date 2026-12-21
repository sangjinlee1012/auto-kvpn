// What each phase of the machine shows: the state, the sentence, the fix, the deadline and the controls. The
// machine is built in each phase directly, so every row states its own expected values.
import Foundation
import Testing
@testable import KVPNCore

struct DisplayTests {
    static let now = Date(timeIntervalSince1970: 10_000)
    static let times = SessionTimes(startedAt: now, expiresAt: now.addingTimeInterval(36_000))
    static let signInID = WorkID<SignInWork>(value: 7)
    static let promptID = WorkID<PromptWork>(value: 8)
    static let codeDeadline = now.addingTimeInterval(240)
    static let network = TunnelNetwork(interface: "utun7", address: "10.1.2.3", dns: ["192.0.2.53"], routes: .split)
    static let up = Connected(tunnel: TransportID(startedAt: now), network: network, since: now, probe: KAISTProbe())

    /// One phase, and what it must show.
    struct Row: CustomTestStringConvertible {
        let name: String
        let phase: Phase
        let connection: Connection
        /// The sentence of a phase without a problem. A problem's own sentence is checked against it.
        let sentence: String?
        let problem: Problem?
        let fix: Fix?
        /// The controls besides the end control.
        let actions: Set<Action>
        /// The end control, by what is held and outstanding.
        let end: EndControl
        /// Whether the helper's last status holds a session, as it does while connected.
        var held = true
        var testDescription: String { name }
    }

    /// A code wait until `codeDeadline`, for prompt `promptID`, whose text is due 20 s after `now`.
    static func codeWait(_ entry: CodeEntry) -> CodeWait {
        CodeWait(deadline: codeDeadline, prompt: promptID, textDueAt: now.addingTimeInterval(SignIn.textExpected), entry: entry)
    }

    static func signingIn(_ step: SignInStep, delivery: CodeDelivery = .automaticSMS) -> Phase {
        .signingIn(SignIn(id: signInID, startedAt: now, delivery: delivery, deadline: now.addingTimeInterval(SignIn.attemptLength),
                          step: step))
    }

    /// Every requested connection offers Save of another account unless an SMS is outstanding, and its end control.
    static let base: Set<Action> = [.changeAccount]

    static let rows: [Row] = [
        Row(name: "observing", phase: .observing, connection: .connecting,
            sentence: "Checking the network.", problem: nil, fix: nil, actions: base, end: .disconnect),
        Row(name: "checking path", phase: .checkingPath(PathCheck(id: WorkID(value: 3), rechecking: nil)), connection: .connecting,
            sentence: "Checking the network.", problem: nil, fix: nil, actions: base, end: .stopTrying, held: false),
        Row(name: "rechecking a captive portal",
            phase: .checkingPath(PathCheck(id: WorkID(value: 3), rechecking: .captivePortal(service: "Wi-Fi"))),
            connection: .waiting, sentence: nil, problem: .captivePortal(service: "Wi-Fi"), fix: .signInPage,
            actions: base.union([.retryNow]), end: .stopTrying, held: false),
        Row(name: "reading the password", phase: .readingPassword(PasswordRead(then: .signIn, keeping: nil)),
            connection: .connecting, sentence: "Signing in to KAIST.", problem: nil, fix: nil, actions: base, end: .stopTrying, held: false),
        Row(name: "recovering after KAIST was silent",
            phase: .recovering(Recovery(cause: .kaistSilent, request: nil, since: now, retryAt: nil)), connection: .connecting,
            sentence: "KAIST did not answer through the tunnel twice in a row. Rebuilding it.", problem: .kaistSilent, fix: nil,
            actions: base, end: .disconnect),
        Row(name: "closing the session", phase: .closingSession(Closing(reason: .accountChanged, stop: nil)),
            connection: .connecting, sentence: "Closing the previous session before signing in.", problem: nil, fix: nil,
            actions: base, end: .stopTrying),
        Row(name: "sign-in started", phase: signingIn(.started), connection: .connecting, sentence: "Signing in to KAIST.",
            problem: nil, fix: nil, actions: base, end: .stopTrying, held: false),
        Row(name: "SMS requested", phase: signingIn(.requestingSMS(at: now)), connection: .connecting,
            sentence: "Signing in to KAIST.", problem: nil, fix: nil, actions: [], end: .cancelSignIn, held: false),
        Row(name: "automatic code", phase: signingIn(.awaitingCode(Self.codeWait(.automatic(late: false)))),
            connection: .connecting, sentence: "Waiting for the SMS code from KAIST. Auto KVPN reads it by itself when it reaches this Mac, usually within 20 s. You can also type it.",
            problem: nil, fix: nil, actions: [.enterCode(promptID)], end: .cancelSignIn, held: false),
        Row(name: "automatic code with a late text", phase: signingIn(.awaitingCode(Self.codeWait(.automatic(late: true)))),
            connection: .waiting, sentence: nil, problem: .signIn(.textNotArrived(deadline: codeDeadline)),
            fix: .enterCode, actions: [.enterCode(promptID), .sendCodeByEmail], end: .cancelSignIn, held: false),
        Row(name: "typed code", phase: signingIn(.awaitingCode(Self.codeWait(.manual(unreadable: nil))), delivery: .typedSMS),
            connection: .actionRequired, sentence: nil, problem: .signIn(.codeNeeded(unreadable: nil)), fix: .enterCode,
            actions: [.enterCode(promptID), .sendCodeByEmail], end: .cancelSignIn, held: false),
        // A sign-in that asked for an email names the email, and offers no second email.
        Row(name: "typed email code",
            phase: signingIn(.awaitingCode(Self.codeWait(.manual(unreadable: nil))), delivery: .typedEmail),
            connection: .actionRequired, sentence: "Enter the code from the email that KAIST sent to your KAIST account's address.",
            problem: .signIn(.emailCodeNeeded), fix: .enterCode, actions: [.enterCode(promptID)], end: .cancelSignIn, held: false),
        Row(name: "typed code without Messages access",
            phase: signingIn(.awaitingCode(Self.codeWait(.manual(unreadable: .permission)))),
            connection: .actionRequired, sentence: nil, problem: .signIn(.codeNeeded(unreadable: .permission)),
            fix: .fullDiskAccess, actions: [.enterCode(promptID), .sendCodeByEmail], end: .cancelSignIn, held: false),
        Row(name: "consent", phase: signingIn(.awaitingConsent(Consent(deadline: codeDeadline))), connection: .actionRequired,
            sentence: "Your code was verified. Replacing the active session ends that connection.",
            problem: .signIn(.consentNeeded), fix: .replaceSession, actions: [.replaceOtherSession(signInID)], end: .keepOtherSession, held: false),
        Row(name: "finishing a code", phase: signingIn(.finishing(after: .code)), connection: .connecting,
            sentence: "Verifying the code.", problem: nil, fix: nil, actions: [], end: .cancelSignIn, held: false),
        Row(name: "finishing a consent", phase: signingIn(.finishing(after: .consent)), connection: .connecting,
            sentence: "Finishing the verified sign-in and replacing the other session. No new code is needed.", problem: nil,
            fix: nil, actions: [], end: .cancelSignIn, held: false),
        Row(name: "starting the tunnel", phase: .startingTunnel(TunnelStart(request: nil)), connection: .connecting,
            sentence: "Starting the tunnel.", problem: nil, fix: nil, actions: base, end: .disconnect, held: false),
        Row(name: "verifying", phase: .verifying(Verifying(tunnel: up.tunnel, network: network, probe: KAISTProbe())),
            connection: .connecting, sentence: "Tunnel configured. Checking KAIST through it.", problem: nil, fix: nil,
            actions: base, end: .disconnect),
        Row(name: "connected", phase: .connected(up), connection: .connected, sentence: "Connected. Renews at "
            + Self.clock(times.expiresAt) + ".", problem: nil, fix: nil,
            actions: base.union([.renewSession(times), .compareRoutes]), end: .disconnect),
        Row(name: "waiting for the server", phase: .waiting(Waiting(problem: .serverUnreachable, retryAt: now.addingTimeInterval(5))),
            connection: .waiting, sentence: nil, problem: .serverUnreachable, fix: nil, actions: base.union([.retryNow]), end: .stopTrying, held: false),
        Row(name: "paused after the SMS", phase: .paused(Pause(problem: .signIn(.interruptedAfterSMS), since: now)),
            connection: .actionRequired, sentence: nil, problem: .signIn(.interruptedAfterSMS), fix: nil,
            actions: base.union([.retryNow, .sendCodeByEmail]), end: .stopTrying, held: false),
        Row(name: "paused after an expired consent", phase: .paused(Pause(problem: .signIn(.consentExpired), since: now)),
            connection: .actionRequired, sentence: nil, problem: .signIn(.consentExpired), fix: .restartReplacement,
            actions: base.union([.signInAgain]), end: .stopTrying, held: false),
        Row(name: "needs Keychain permission", phase: .needsKeychainPermission(KeychainWait(problem: .denied(-25293), then: .signIn)),
            connection: .actionRequired, sentence: nil, problem: .keychain(.denied(-25293)), fix: .allowKeychainAccess,
            actions: base, end: .stopTrying, held: false),
        Row(name: "blocked by the helper", phase: .blocked(Blocked(problem: .helperUnanswered)), connection: .waiting,
            sentence: nil, problem: .helperUnanswered, fix: .restartHelper, actions: base.union([.retryNow]), end: .stopTrying, held: false),
        Row(name: "asleep", phase: .asleep(Asleep(since: now, holding: nil)), connection: .waiting, sentence: nil,
            problem: .asleep, fix: nil, actions: base, end: .disconnect),
    ]

    static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// A requested machine in `phase`, with a helper that holds a session unless `held` is false, so a connected phase
    /// can renew, and
    /// the renewal of Activity row `renewal` in progress when one is given.
    static func machine(_ phase: Phase, renewal: UUID? = nil, held: Bool = true) -> Machine {
        var machine = Machine(requested: true, account: MachineBench.account, build: "test", at: now)
        var request = Requested(phase: phase)
        request.credential = .held
        if let renewal {
            request.renewal = RenewalRecord(row: renewal, startedAt: now, evidence: RenewalEvidence(trigger: .scheduled, build: "test"))
        }
        machine.connection = .requested(request)
        machine.helper.status = held ? .connected(startedAt: times.startedAt, expiresAt: times.expiresAt) : .stopped
        return machine
    }

    /// Each phase shows its state, its sentence or its problem's own sentence, its fix and exactly its controls.
    @Test(arguments: rows)
    func eachPhaseShowsItsSentenceFixAndControls(_ row: Row) {
        let display = Display(Self.machine(row.phase, held: row.held), at: Self.now)
        #expect(display.connection == row.connection)
        #expect(display.problem == row.problem)
        #expect(display.sentence == row.sentence ?? row.problem?.sentence)
        #expect(display.fix == row.fix)
        #expect(display.actions == row.actions.union([.end(row.end)]))
        #expect(display.end == row.end)
        // The quit control is named by the same cost as the end control.
        let quit: QuitCost = row.end == .disconnect ? .disconnects
            : row.end == .cancelSignIn || row.end == .keepOtherSession ? .cancelsSignIn : .nothing
        #expect(display.quit == quit)
    }

    /// Off and a stop the helper has not confirmed offer Connect and no end control. The stop has its own headline.
    /// Its controls appear only where one is needed: Disconnect again when that choice could not be saved, and
    /// Retry Now when the helper did not finish the stop.
    @Test func offAndDisconnectingOfferConnect() {
        var machine = Self.machine(.observing)
        machine.connection = .off(Off(problem: nil))
        machine.helper.status = .stopped
        let off = Display(machine, at: Self.now)
        #expect(off.connection == .off && off.title == "Off")
        #expect(off.sentence == "Disconnected.")
        #expect(off.actions == [.connect, .changeAccount])
        machine.connection = .disconnecting(Disconnecting(stop: WorkID(value: 4), choiceProblem: nil))
        let stopping = Display(machine, at: Self.now)
        #expect(stopping.connection == .off && stopping.title == "Disconnecting…")
        #expect(stopping.sentence == "Waiting for the system helper to confirm that the tunnel stopped and the session logged out.")
        #expect(stopping.actions == [.connect, .changeAccount])
        // The sentence asks to choose Disconnect again, so Disconnect is offered, in Off as while disconnecting.
        for connection in [ConnectionState.off(Off(problem: .choiceNotSaved(.disconnect))),
                           .disconnecting(Disconnecting(stop: nil, choiceProblem: .choiceNotSaved(.disconnect)))] {
            machine.connection = connection
            let unsaved = Display(machine, at: Self.now)
            #expect(unsaved.actions == [.connect, .end(.disconnect), .changeAccount])
            #expect(unsaved.sentence.contains("choose Disconnect again"))
        }
        // A failure the helper does not retry by itself asks for Retry Now, which sends the stop again.
        machine.connection = .disconnecting(Disconnecting(stop: nil, choiceProblem: nil))
        machine.helper.status?.network = .failed(.routeConflict)
        let failed = Display(machine, at: Self.now)
        #expect(failed.connection == .actionRequired)
        #expect(failed.actions == [.connect, .retryNow, .changeAccount])
        var stop = MachineBench(requested: false)
        stop.machine = machine
        #expect(stop.send(.retryNow).contains { if case .sendHelper(_, .stop) = $0 { return true }; return false })
    }

    /// Progress during a renewal is Renewing. A problem during it keeps its own state.
    @Test func progressDuringARenewalIsRenewing() {
        for row in Self.rows {
            let display = Display(Self.machine(row.phase, renewal: UUID(), held: row.held), at: Self.now)
            let expected: Connection = row.connection == .connecting ? .renewing : row.connection
            #expect(display.connection == expected, "\(row.name)")
            #expect(display.renewal != nil)
        }
        #expect(Display(Self.machine(Self.rows[0].phase), at: Self.now).renewal == nil)
    }

    /// A control of the machine is offered only until its deadline, and its fix with it.
    @Test func aPassedDeadlineWithdrawsItsControl() {
        let typed = Self.machine(Self.signingIn(.awaitingCode(Self.codeWait(.manual(unreadable: nil)))))
        let late = Self.machine(Self.signingIn(.awaitingCode(Self.codeWait(.automatic(late: true)))))
        let consent = Self.machine(Self.signingIn(.awaitingConsent(Consent(deadline: Self.codeDeadline))))
        for (machine, end) in [(typed, EndControl.cancelSignIn), (late, .cancelSignIn), (consent, .keepOtherSession)] {
            let before = Display(machine, at: Self.codeDeadline.addingTimeInterval(-1))
            let after = Display(machine, at: Self.codeDeadline)
            #expect(before.fix != nil)
            #expect(after.fix == nil)
            #expect(after.actions == [.end(end)])
        }
    }

    /// The code and consent deadlines the sign-in holds are the ones shown, with what they ask for.
    @Test func theSignInsDeadlineIsShown() {
        let cases: [(SignInStep, Deadline.Kind, String)] = [
            (.awaitingCode(Self.codeWait(.automatic(late: false))), .automaticCode, "Waiting for the KVPN text until"),
            (.awaitingCode(Self.codeWait(.automatic(late: true))), .typedCode, "Enter by"),
            (.awaitingCode(Self.codeWait(.manual(unreadable: nil))),
             .typedCode, "Enter by"),
            (.awaitingConsent(Consent(deadline: Self.codeDeadline)), .consent, "Confirm by"),
        ]
        for (step, kind, title) in cases {
            let display = Display(Self.machine(Self.signingIn(step)), at: Self.now)
            #expect(display.deadline == Deadline(kind: kind, date: Self.codeDeadline))
            #expect(display.deadline?.title(relativeTo: Self.now).hasPrefix(title) == true)
            // The code dialog always says until when a typed code is accepted.
            let dialog = kind == .consent ? nil : Deadline(kind: .typedCode, date: Self.codeDeadline)
            #expect(display.codeDeadline == dialog)
        }
        #expect(Display(Self.machine(Self.signingIn(.started)), at: Self.now).deadline == nil)
    }

    /// A Keychain warning on a working tunnel shows Connected with the warning and its fix, and no renewal.
    /// The denial after a reinstall names the reinstall, never the error number.
    @Test func aKeychainWarningOnAWorkingTunnelShowsConnected() {
        var machine = Self.machine(.connected(Self.up))
        guard case .requested(var request) = machine.connection else { return }
        request.credential = .unavailable(.denied(-25293))
        machine.connection = .requested(request)
        let display = Display(machine, at: Self.now)
        #expect(display.connection == .connected)
        #expect(display.problem == .keychain(.denied(-25293)))
        #expect(display.fix == .allowKeychainAccess)
        #expect(display.renewableSession == nil)
        let renewal = "The renewal at " + Self.clock(Self.times.expiresAt) + " needs Keychain access."
        #expect(display.warning == renewal)
        #expect(display.sentence == "Connected. Renews at " + Self.clock(Self.times.expiresAt) + ". " + renewal + " Auto KVPN was "
                + "reinstalled, so macOS needs your permission again to read the KAIST password. Choose Allow Keychain Access…, "
                + "then Allow in the macOS dialog. You do not need to re-enter the KAIST password.")
        // The panel's action row offers the fix that shows macOS's dialog, before Renew Session would be.
        let row = StatusSnapshot(display: display).actionRow
        #expect(row.leading == [ConnectionButton(title: "Allow Keychain Access…", command: .fix(.allowKeychainAccess), prominent: true)])
    }

    /// The status view's one action row: the leading buttons in a fixed order, the end control alone at the trailing
    /// edge whenever it is offered, named by what ending costs, and at most one prominent button, the fix, which leads.
    @Test func eachStateShowsOneOrderedActionRow() {
        let order = ["Enter Verification Code…", "Retry Now", "Request New Code", "Send Code by Email", "Renew Session…", "Connect"]
        let expected: [String: [String]] = [
            "observing": [],
            "rechecking a captive portal": ["Open Network Sign-in Page", "Retry Now"],
            "automatic code": ["Enter Verification Code…"],
            "automatic code with a late text": ["Enter Verification Code…", "Send Code by Email"],
            "typed code": ["Enter Verification Code…", "Send Code by Email"],
            "typed email code": ["Enter Verification Code…"],
            "typed code without Messages access": ["Open Full Disk Access Settings…", "Enter Verification Code…", "Send Code by Email"],
            "consent": ["Replace Other Session"],
            "connected": ["Renew Session…"],
            "waiting for the server": ["Retry Now"],
            "paused after the SMS": ["Request New Code", "Send Code by Email"],
            "paused after an expired consent": ["Sign In Again"],
            "needs Keychain permission": ["Allow Keychain Access…"],
        ]
        for row in Self.rows {
            let actions = StatusSnapshot(display: Display(Self.machine(row.phase, held: row.held), at: Self.now)).actionRow
            let titles = actions.leading.map(\.title)
            if let leading = expected[row.name] { #expect(titles == leading, "\(row.name)") }
            #expect(actions.trailing == ConnectionButton(title: row.end.title, command: .act(.end(row.end)), prominent: false),
                    "\(row.name)")
            let fixShown = row.fix != nil
            #expect(actions.leading.map(\.prominent) == titles.indices.map { $0 == 0 && fixShown }, "\(row.name)")
            let positions = titles.dropFirst(fixShown ? 1 : 0).compactMap { order.firstIndex(of: $0) }
            #expect(positions.count == titles.count - (fixShown ? 1 : 0) && positions == positions.sorted(), "\(row.name)")
        }

        // Off offers a prominent Connect and no end control, and so does a stop the helper has not confirmed.
        var machine = Self.machine(.observing)
        machine.connection = .off(Off(problem: nil))
        machine.helper.status = .stopped
        let off = StatusSnapshot(display: Display(machine, at: Self.now)).actionRow
        #expect(off == ConnectionActionRow(leading: [ConnectionButton(title: "Connect", command: .act(.connect), prominent: true)]))
        // Beside a fix, Connect follows it and is not prominent.
        machine.connection = .off(Off(problem: .settingsUnreadable(path: "settings.json", format: nil)))
        let unreadable = StatusSnapshot(display: Display(machine, at: Self.now)).actionRow
        #expect(unreadable.leading.map(\.title) == ["Open Account Settings…", "Connect"])
        #expect(unreadable.leading.map(\.prominent) == [true, false])
        machine.connection = .disconnecting(Disconnecting(stop: nil, choiceProblem: nil))
        let stopping = StatusSnapshot(display: Display(machine, at: Self.now)).actionRow
        #expect(stopping == off)
        #expect(EndControl.allCases.map(\.title) == ["Disconnect", "Cancel Sign-in", "Keep Other Session", "Stop Trying"])
    }

    /// While the SMS is outstanding, Save of another account is withheld, and Settings says why.
    @Test func anotherAccountIsWithheldWhileTheSMSIsOutstanding() {
        let display = Display(Self.machine(Self.signingIn(.requestingSMS(at: Self.now))), at: Self.now)
        #expect(!display.actions.contains(.changeAccount))
        #expect(display.accountChangeRefusal
                == "A sign-in is waiting for its verification code. Save the new account after it finishes, or choose Cancel Sign-in first.")
        let consent = Display(Self.machine(Self.signingIn(.awaitingConsent(Consent(deadline: Self.codeDeadline)))), at: Self.now)
        #expect(consent.accountChangeRefusal?.hasSuffix(", or choose Keep Other Session first.") == true)
    }
}
