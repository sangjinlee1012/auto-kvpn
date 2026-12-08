// The connection machine's transitions, without a runner: each test builds a machine in a phase, sends
// events and checks the next state and the effects. No fake, no timer, no callback.
import Foundation
import Testing
@testable import KVPNCore

extension DNSCheck {
    /// A routine check that the one offered server answered in `milliseconds`, or that it left unanswered.
    static func answer(_ milliseconds: Double?) -> DNSCheck {
        DNSCheck(attempts: [Attempt(server: "192.0.2.53", outcome: .answer(milliseconds))])
    }
}

extension Result where Success == Double, Failure == ProbeFailure {
    /// A probe that answered in `milliseconds`, or that got no answer within 5 s.
    static func answer(_ milliseconds: Double?) -> ProbeOutcome {
        milliseconds.map { .success($0) } ?? .failure(.noAnswer(seconds: 5))
    }
}

/// A machine with a requested connection, and a clock the test moves by hand.
struct MachineBench {
    static let start = Date(timeIntervalSince1970: 10_000)
    static let account = Account(username: "synthetic", realm: "KAIST Members")

    var machine: Machine
    var now = MachineBench.start

    init(requested: Bool = true) {
        machine = Machine(requested: requested, account: Self.account, build: "test", at: Self.start,
                          seed: UUID(uuid: (1, 2, 3, 4, 5, 6, 7, 8, 0, 0, 0, 0, 0, 0, 0, 0)))
    }

    var phase: Phase? {
        guard case .requested(let request) = machine.connection else { return nil }
        return request.phase
    }

    var signIn: SignIn? {
        guard case .signingIn(let signIn)? = phase else { return nil }
        return signIn
    }

    @discardableResult
    mutating func send(_ event: Event) -> [Effect] { machine.handle(event, at: now) }

    mutating func advance(to date: Date) -> [Effect] {
        now = date
        return send(.clock)
    }

    /// The first helper request among `effects` of the given operation.
    func request(_ effects: [Effect], _ operation: HelperRequest) -> WorkID<HelperRequestWork>? {
        for case .sendHelper(let id, let sent) in effects where sent == operation { return id }
        return nil
    }

    /// Answer the first status poll with `status`, as at launch.
    @discardableResult
    mutating func answerPoll(_ status: HelperStatus) -> [Effect] {
        let effects = send(.refresh)
        guard let id = request(effects, .status) else { return effects }
        return effects + send(.helperReplied(id, .status(status)))
    }

    /// From launch with a stopped helper to a running worker that has not requested an SMS yet.
    mutating func startSignIn(credential: Credential = .held) {
        if case .requested(var request) = machine.connection {
            request.credential = credential
            machine.connection = .requested(request)
        }
        let effects = answerPoll(.stopped)
        for case .checkPath(let id) in effects { send(.pathReported(id, Self.goodPath)) }
    }

    /// A sign-in whose worker waits for the code until the attempt's end.
    mutating func awaitCode(automatic: Bool, unreadable: SMSReason? = nil) {
        startSignIn()
        guard let signIn else { return }
        send(.worker(signIn.id, .smsRequested))
        send(.worker(signIn.id, .waitingForCode(automatic: automatic, unreadable: unreadable, deadline: signIn.deadline)))
    }

    /// What the person sees now.
    var display: Display { Display(machine, at: now) }

    /// From launch to a tunnel that KAIST answers, adopted from the helper with its password read.
    mutating func connect(expiresAt: Date = MachineBench.start.addingTimeInterval(36_000)) {
        answerPoll(.connected(startedAt: now, expiresAt: expiresAt))
        send(.passwordRead(.read))
        if case .verifying(let verifying)? = phase, let probe = verifying.probe.inFlight {
            send(.kaistProbed(probe, .answer(12)))
        }
    }

    /// A verified sign-in that waits for consent to replace another session until `deadline`.
    mutating func awaitConsent(until deadline: Date) {
        startSignIn()
        guard let signIn else { return }
        send(.worker(signIn.id, .smsRequested))
        send(.worker(signIn.id, .consentNeeded(deadline: deadline)))
    }

    static let goodPath = PathReport(
        network: NetworkObservation(service: "Wi-Fi", interface: "en0", address: "192.0.2.10", dnsServers: ["192.0.2.1"]),
        internet: .reachable(milliseconds: 9), server: .reachable(milliseconds: 8))
}

extension Array where Element == Effect {
    var startsSignIn: Bool {
        contains { if case .startSignIn = $0 { return true }; return false }
    }

    var cancelsSignIn: Bool {
        contains { if case .cancelSignIn = $0 { return true }; return false }
    }

    var addsActivityRow: Bool {
        contains { if case .record(.add) = $0 { return true }; return false }
    }

    func sends(_ operation: HelperRequest) -> Bool {
        contains { if case .sendHelper(_, let sent) = $0 { return sent == operation }; return false }
    }
}

struct ConnectionMachineTests {
    @Test func launchWithAStoppedHelperChecksThePathBeforeTheSignIn() {
        var bench = MachineBench()
        let effects = bench.answerPoll(.stopped)
        #expect(!effects.startsSignIn)
        guard case .checkingPath(let check)? = bench.phase else { Issue.record("no path check"); return }
        let read = bench.send(.pathReported(check.id, MachineBench.goodPath))
        #expect(read == [.readPassword(MachineBench.account)])
        let started = bench.send(.passwordRead(.read))
        #expect(started.startsSignIn)
        #expect(bench.signIn?.step == .started)
    }

    /// A network report before the helper's first status starts nothing: the status decides, so a tunnel
    /// that already runs is adopted instead of signed in again.
    @Test func aNetworkReportBeforeTheFirstStatusWaitsForIt() {
        var bench = MachineBench()
        #expect(bench.send(.networkChanged(.online)).isEmpty)
        #expect(bench.phase == .observing(Observing(request: nil, reason: .launch)))
        let effects = bench.answerPoll(.connected(startedAt: bench.now, expiresAt: bench.now.addingTimeInterval(36_000)))
        #expect(!effects.startsSignIn)
        guard case .verifying? = bench.phase else { Issue.record("the running tunnel was not adopted"); return }
    }

    /// Each step of a sign-in after its SMS request, reached through the machine's own events.
    enum OutstandingStep: CaseIterable, CustomTestStringConvertible {
        case requestingSMS, automaticCode, typedCode, consent, finishingCode, finishingConsent

        var testDescription: String { "\(self)" }

        func reach(_ bench: inout MachineBench) {
            switch self {
            case .requestingSMS:
                bench.startSignIn()
                if let signIn = bench.signIn { bench.send(.worker(signIn.id, .smsRequested)) }
            case .automaticCode: bench.awaitCode(automatic: true)
            case .typedCode: bench.awaitCode(automatic: false)
            case .consent: bench.awaitConsent(until: bench.now.addingTimeInterval(120))
            case .finishingCode:
                bench.awaitCode(automatic: false)
                if let prompt = bench.display.codePrompt, let code = SMSCode("123456") { bench.send(.submitCode(prompt, code)) }
            case .finishingConsent:
                bench.awaitConsent(until: bench.now.addingTimeInterval(120))
                if let signIn = bench.signIn { bench.send(.replaceOtherSession(signIn.id)) }
            }
        }
    }

    /// The controls that act on an outstanding sign-in without ending it.
    static let controls: [Event] = [
        .connect(.saved), .retryNow, .refresh, .keychainAccessAllowed,
        .accountSaved(MachineBench.account, passwordGiven: true),
        .accountSaved(MachineBench.account, passwordGiven: false),
        .renewSession(SessionTimes(startedAt: MachineBench.start, expiresAt: MachineBench.start.addingTimeInterval(36_000))),
        .compareRoutes,
    ]

    /// Every other event that does not come from the sign-in's worker: a control, a stale or unrelated result,
    /// macOS and the timer.
    static let otherEvents: [Event] = [
        .disconnect(.saved), .accountSaved(Account(username: "other", realm: "KAIST Members"), passwordGiven: true),
        .replaceOtherSession(WorkID(value: 999)), .submitCode(WorkID(value: 999), SMSCode("654321")!),
        .helperReplied(WorkID(value: 999), .status(.stopped)), .helperReplied(WorkID(value: 999), .unanswered),
        .pathReported(WorkID(value: 999), MachineBench.goodPath), .kaistProbed(WorkID(value: 999), .answer(12)),
        .routesCompared(WorkID(value: 999), viaVPN: .success(10), direct: .success(20)),
        .passwordRead(.read), .passwordRead(.failed(.missing)),
        .networkChanged(.online), .networkChanged(.offline), .networkChanged(.unknown),
        .willSleep, .didWake, .clock,
    ]

    /// SGN-4: once the SMS was requested, no event other than the worker's starts another sign-in, at any step.
    /// The controls neither cancel nor change the sign-in.
    /// Checks SGN-4.
    @Test(arguments: OutstandingStep.allCases)
    func nothingStartsAnotherSignInWhileItsSMSIsOutstanding(_ step: OutstandingStep) {
        for event in Self.controls + Self.otherEvents {
            var bench = MachineBench()
            step.reach(&bench)
            let before = bench.signIn
            #expect(before?.smsRequested == true, "\(step)")
            let effects = bench.send(event)
            #expect(!effects.startsSignIn, "\(step), \(event)")
            if Self.controls.contains(event) {
                #expect(!effects.cancelsSignIn, "\(step), \(event)")
                #expect(bench.signIn == before, "\(step), \(event)")
            }
        }
        // The helper's status answering a poll starts nothing either, stopped or running.
        for status in [HelperStatus.stopped, .connected(startedAt: MachineBench.start, expiresAt: MachineBench.start.addingTimeInterval(36_000))] {
            var bench = MachineBench()
            step.reach(&bench)
            #expect(!bench.answerPoll(status).startsSignIn, "\(step), \(status)")
        }
    }

    /// D4: the runner refuses another account while an SMS is outstanding. Should the event reach the
    /// machine anyway, it changes nothing.
    @Test func anotherAccountDuringAnOutstandingSMSChangesNothing() {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        let before = bench.machine
        let effects = bench.send(.accountSaved(Account(username: "other", realm: "KAIST Members"), passwordGiven: true))
        #expect(effects.isEmpty)
        #expect(bench.machine == before)
    }

    /// Before the SMS request another account closes the old session, then signs in with the new one.
    @Test func anotherAccountBeforeTheSMSClosesTheOldSessionFirst() {
        var bench = MachineBench()
        bench.startSignIn()
        guard let signIn = bench.signIn else { Issue.record("no sign-in"); return }
        let other = Account(username: "other", realm: "KAIST Members")
        let effects = bench.send(.accountSaved(other, passwordGiven: false))
        #expect(effects.contains(.cancelSignIn(signIn.id)))
        #expect(effects.contains(.forgetPassword))
        guard case .closingSession(let closing)? = bench.phase, let stop = closing.stop else {
            Issue.record("the old session was not closed"); return
        }
        #expect(closing.reason == .accountChanged)
        #expect(bench.machine.account == other)
        let next = bench.send(.helperReplied(stop, .status(.stopped)))
        guard case .checkingPath? = bench.phase else { Issue.record("no path check after closing"); return }
        #expect(!next.startsSignIn)
    }

    /// SGN-9: the one code deadline passes, whether Messages or the person was to supply the code. The sign-in
    /// pauses with Retry Now. While Messages was read, the pause says no KVPN text reached this Mac, and the
    /// machine keeps that for the SMS code delivery readiness item (RDY-2). With Automatic SMS off no text was
    /// expected, so the pause says only that no code was entered.
    /// Checks SGN-9, SGN-12 and RDY-2.
    @Test(arguments: [true, false])
    func theAttemptDeadlinePausesWithTheNoTextProblem(automatic: Bool) {
        var bench = MachineBench()
        bench.awaitCode(automatic: automatic)
        guard let signIn = bench.signIn, case .awaitingCode(let wait) = signIn.step else { Issue.record("no code wait"); return }
        #expect(signIn.deadline == bench.now.addingTimeInterval(SignIn.attemptLength))
        #expect(wait.deadline == signIn.deadline)
        if automatic { bench.advance(to: wait.textDueAt) }
        #expect(bench.phase?.deadline == signIn.deadline)
        #expect(!bench.advance(to: signIn.deadline.addingTimeInterval(-1)).cancelsSignIn)
        #expect(bench.signIn?.id == signIn.id)
        #expect(bench.machine.requestedText == nil)
        let effects = bench.advance(to: signIn.deadline)
        #expect(effects.contains(.cancelSignIn(signIn.id)))
        guard case .paused? = bench.phase else { Issue.record("not paused"); return }
        if automatic {
            #expect(bench.phase?.problem == .signIn(.codeTimedOut(unreadable: nil)))
            #expect(bench.display.sentence == "No KVPN text reached this Mac, and no code was typed before the sign-in's deadline. "
                    + "This sign-in has ended. If the KVPN text is not on your iPhone either, KAIST did not send it. Choose "
                    + "Retry Now to request a new code, which invalidates the earlier one, or Disconnect to stop.")
            #expect(bench.machine.requestedText == .missing(since: signIn.deadline))
        } else {
            #expect(bench.phase?.problem == .signIn(.codeNotEntered))
            #expect(bench.machine.requestedText == nil)
        }
        let retry = bench.send(.retryNow)
        guard case .checkingPath? = bench.phase else { Issue.record("Retry Now did not check the path"); return }
        #expect(!retry.startsSignIn)
    }

    /// RDY-2: a code read from Messages shows that the requested text arrived. The worker's own end of an
    /// automatic wait counts as a missing text, as the machine's deadline does.
    /// Checks RDY-2.
    @Test func eachEndOfAnAutomaticWaitRecordsWhetherTheTextArrived() {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        guard let first = bench.signIn else { Issue.record("no sign-in"); return }
        bench.now = first.startedAt.addingTimeInterval(7)
        bench.send(.worker(first.id, .codeRead))
        #expect(bench.machine.requestedText == .arrived(bench.now))

        var timedOut = MachineBench()
        timedOut.awaitCode(automatic: true)
        guard let second = timedOut.signIn else { Issue.record("no sign-in"); return }
        timedOut.now = second.startedAt.addingTimeInterval(60)
        timedOut.send(.worker(second.id, .failed(.codeTimedOut(unreadable: nil))))
        #expect(timedOut.machine.requestedText == .missing(since: timedOut.now))
        guard case .paused? = timedOut.phase else { Issue.record("not paused"); return }
    }

    /// SGN-9: a code typed before the attempt's end counts after automatic reading has waited.
    /// Checks SGN-9.
    @Test func aCodeTypedAfterAutomaticReadingWaitedIsAccepted() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        let signIn = try #require(bench.signIn)
        guard case .awaitingCode(let automatic) = signIn.step else { Issue.record("no code wait"); return }
        bench.now = signIn.startedAt.addingTimeInterval(200)
        bench.send(.worker(signIn.id, .waitingForCode(automatic: false, unreadable: .noMessages, deadline: signIn.deadline)))
        guard case .awaitingCode(let wait) = try #require(bench.signIn).step else { Issue.record("no code wait"); return }
        #expect(wait.entry == .manual(unreadable: .noMessages))
        #expect(wait.deadline == signIn.deadline)
        let prompt = wait.prompt
        #expect(prompt == automatic.prompt)
        bench.now = signIn.deadline.addingTimeInterval(-5)
        let code = try #require(SMSCode("123456"))
        #expect(bench.send(.submitCode(prompt, code)) == [.submitCode(signIn.id, code)])
        #expect(bench.signIn?.step == .finishing(after: .code))
    }

    /// SGN-1: a code can be typed while Messages is still read, and it finishes the wait without another request.
    /// Checks SGN-1 and SGN-4.
    @Test func aCodeCanBeTypedDuringAnAutomaticWait() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        let signIn = try #require(bench.signIn)
        let prompt = try #require(bench.display.codePrompt)
        #expect(bench.display.connection == .connecting)
        let code = try #require(SMSCode("123456"))
        #expect(bench.send(.submitCode(prompt, code)) == [.submitCode(signIn.id, code)])
        #expect(bench.signIn?.step == .finishing(after: .code))
    }

    /// SGN-1: a typed code and a code read from Messages race safely. The first one sent wins, and the other
    /// emits nothing: no second code and no new sign-in.
    /// Checks SGN-1 and SGN-4.
    @Test(arguments: [true, false])
    func aTypedAndAReadCodeRaceSafely(typedFirst: Bool) throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        let signIn = try #require(bench.signIn)
        let prompt = try #require(bench.display.codePrompt)
        let code = try #require(SMSCode("123456"))
        let typed = Event.submitCode(prompt, code)
        let read = Event.worker(signIn.id, .codeRead)
        let first = bench.send(typedFirst ? typed : read)
        #expect(first == (typedFirst ? [.submitCode(signIn.id, code)] : []))
        #expect(bench.signIn?.step == .finishing(after: .code))
        #expect(bench.send(typedFirst ? read : typed).isEmpty)
        #expect(bench.send(typed).isEmpty)
        #expect(bench.signIn?.step == .finishing(after: .code))
    }

    /// SGN-1: when no text has reached this Mac 20 s after the request, the person is asked for the code from the
    /// iPhone, with the one deadline. The timer wakes once for it, and Messages is still read.
    /// Checks SGN-1, SGN-9 and SGN-12.
    @Test func aLateTextAsksForTheCodeFromTheIPhone() throws {
        var bench = MachineBench()
        bench.startSignIn()
        let signIn = try #require(bench.signIn)
        bench.send(.worker(signIn.id, .smsRequested))
        let requestedAt = bench.now
        bench.now.addTimeInterval(3)
        bench.send(.worker(signIn.id, .waitingForCode(automatic: true, unreadable: nil, deadline: signIn.deadline)))
        let textDue = requestedAt.addingTimeInterval(20)
        #expect(bench.phase?.deadline == textDue)
        // Only the helper's routine status poll may share the timer.
        #expect(bench.advance(to: textDue.addingTimeInterval(-1)).filter { if case .sendHelper(_, .status) = $0 { return false }; return true }.isEmpty)
        #expect(bench.display.connection == .connecting)
        #expect(bench.display.deadline == Deadline(kind: .automaticCode, date: signIn.deadline))

        #expect(bench.advance(to: textDue).filter { if case .sendHelper(_, .status) = $0 { return false }; return true }.isEmpty)
        let display = bench.display
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        #expect(display.connection == .actionRequired)
        #expect(display.problem == .signIn(.textNotArrived(deadline: signIn.deadline)))
        #expect(display.sentence == "The KVPN text has not reached this Mac. If it is on your iPhone, choose Enter "
                + "Verification Code… and type it by \(formatter.string(from: signIn.deadline)). If the KVPN text is not on "
                + "your iPhone either, KAIST did not send it.")
        #expect(display.fix == .enterCode)
        #expect(display.codePrompt != nil)
        #expect(display.deadline == Deadline(kind: .typedCode, date: signIn.deadline))
        // The one timer next wakes at the attempt's end, not again for the late text.
        #expect(bench.phase?.deadline == signIn.deadline)
        // A text that arrives late is still read.
        #expect(bench.send(.worker(signIn.id, .codeRead)).isEmpty)
        #expect(bench.signIn?.step == .finishing(after: .code))
    }

    /// A reason change keeps the open prompt, so a code typed into it still counts.
    @Test func aNewReasonKeepsTheOpenPrompt() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: false, unreadable: .permission)
        let signIn = try #require(bench.signIn)
        guard case .awaitingCode(let first) = signIn.step else { Issue.record("no prompt"); return }
        bench.send(.worker(signIn.id, .waitingForCode(automatic: false, unreadable: .database, deadline: signIn.deadline)))
        guard case .awaitingCode(let second) = try #require(bench.signIn).step else { Issue.record("no wait"); return }
        #expect(second.prompt == first.prompt)
        #expect(second.entry == .manual(unreadable: .database))
    }

    /// D5 and SGN-5: a sign-in interrupted after its SMS request pauses, and the pause stays while the Mac is
    /// offline and after the network returns.
    /// Checks SGN-5.
    @Test func aPauseAfterTheSMSStaysVisibleOfflineAndOnline() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        let signIn = try #require(bench.signIn)
        #expect(bench.send(.networkChanged(.offline)) == [.cancelSignIn(signIn.id)])
        let paused = Phase.paused(Pause(problem: .signIn(.interruptedAfterSMS), since: bench.now))
        #expect(bench.phase == paused)
        bench.now.addTimeInterval(30)
        #expect(bench.send(.networkChanged(.offline)).isEmpty)
        #expect(bench.phase == paused)
        #expect(bench.send(.networkChanged(.online)).isEmpty)
        #expect(bench.phase == paused)
    }

    /// A refused code request ends the sign-in at once and pauses: no automatic attempt requests another text,
    /// and Retry Now does.
    /// Checks SGN-5 and SGN-11.
    @Test func aRefusedCodeRequestPausesAtOnceWithRetryNow() throws {
        var bench = MachineBench()
        bench.startSignIn()
        let signIn = try #require(bench.signIn)
        bench.send(.worker(signIn.id, .smsRequested))
        let reply = try #require(CodeRequestReply(worker: ["http_status": 200, "json": true, "length": 16,
            "shape": ["object": [["key": ["string": "result"], "value": ["boolean": false]]]]]))
        #expect(bench.send(.worker(signIn.id, .codeRequested(reply))).isEmpty)
        let refused = SignInFailure(workerError: ["kind": "code-refused"])
        #expect(refused == .codeRequestRefused)
        #expect(bench.send(.worker(signIn.id, .failed(refused))) == [.cancelSignIn(signIn.id)])
        #expect(bench.phase == .paused(Pause(problem: .signIn(.codeRequestRefused), since: bench.now)))
        #expect(bench.display.connection == .actionRequired)
        #expect(bench.display.actions.contains(.retryNow))
        #expect(bench.display.sentence == "KAIST did not accept the request for an SMS code. Choose Retry Now to request "
            + "again, or check the KAIST VPN web page.")
        #expect(!bench.advance(to: bench.now.addingTimeInterval(3600)).startsSignIn)
        #expect(!bench.send(.networkChanged(.online)).startsSignIn)
        #expect(bench.phase == .paused(Pause(problem: .signIn(.codeRequestRefused), since: MachineBench.start)))
        #expect(bench.send(.retryNow).contains { if case .checkPath = $0 { return true }; return false })
    }

    /// Before the SMS request a lost network waits and retries by itself.
    @Test func aLostNetworkBeforeTheSMSWaitsWithoutPausing() throws {
        var bench = MachineBench()
        bench.startSignIn()
        let signIn = try #require(bench.signIn)
        #expect(bench.send(.networkChanged(.offline)) == [.cancelSignIn(signIn.id)])
        #expect(bench.phase == .waiting(Waiting(problem: .noNetwork, retryAt: nil)))
        bench.send(.networkChanged(.online))
        guard case .checkingPath? = bench.phase else { Issue.record("no path check"); return }
    }

    /// Sleep after the SMS request holds the pause through wake.
    @Test func sleepAfterTheSMSHoldsThePauseThroughWake() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: false)
        let signIn = try #require(bench.signIn)
        #expect(bench.send(.willSleep) == [.cancelSignIn(signIn.id)])
        bench.now.addTimeInterval(3_600)
        #expect(bench.send(.didWake).isEmpty)
        #expect(bench.phase == .paused(Pause(problem: .signIn(.interruptedAfterSMS), since: MachineBench.start)))
    }

    /// D2 and INS-4: an adopted tunnel whose password cannot be read stays Connected. The credential region
    /// records the problem.
    @Test func aKeychainWarningOnAWorkingTunnelStaysConnected() throws {
        var bench = MachineBench()
        let status = HelperStatus.connected(startedAt: bench.now, expiresAt: bench.now.addingTimeInterval(36_000))
        let effects = bench.answerPoll(status)
        #expect(effects.contains(.readPassword(MachineBench.account)))
        guard case .verifying(let verifying)? = bench.phase, let probe = verifying.probe.inFlight else {
            Issue.record("not verifying"); return
        }
        bench.send(.passwordRead(.failed(.denied(-25293))))
        bench.send(.kaistProbed(probe, .answer(12)))
        guard case .connected? = bench.phase, case .requested(let request) = bench.machine.connection else {
            Issue.record("not connected"); return
        }
        #expect(request.credential == .unavailable(.denied(-25293)))
        #expect(bench.phase?.needsPerson == false)
    }

    /// RNW-3: a requested renewal whose password cannot be read keeps the tunnel, needs the person, and
    /// continues when Allow Keychain Access succeeds.
    @Test func aRequestedRenewalWithoutItsPasswordKeepsTheTunnel() throws {
        var bench = MachineBench()
        let times = SessionTimes(startedAt: bench.now, expiresAt: bench.now.addingTimeInterval(36_000))
        let status = HelperStatus.connected(startedAt: times.startedAt, expiresAt: times.expiresAt)
        bench.answerPoll(status)
        guard case .verifying(let verifying)? = bench.phase, let probe = verifying.probe.inFlight else {
            Issue.record("not verifying"); return
        }
        bench.send(.kaistProbed(probe, .answer(12)))
        bench.send(.passwordRead(.failed(.denied(-25293))))
        // A credential that is known to be unavailable cannot renew.
        #expect(bench.send(.renewSession(times)).isEmpty)
        bench.send(.keychainAccessAllowed)
        guard case .connected? = bench.phase else { Issue.record("not connected"); return }

        // A password that becomes unreadable between the check and the renewal keeps the tunnel.
        if case .requested(var request) = bench.machine.connection {
            request.credential = .notRead
            bench.machine.connection = .requested(request)
        }
        let renew = bench.send(.renewSession(times))
        #expect(renew.contains(.readPassword(MachineBench.account)))
        let failed = bench.send(.passwordRead(.failed(.missing)))
        guard case .connected? = bench.phase, case .requested(let request) = bench.machine.connection,
              let renewal = request.renewal else { Issue.record("the tunnel was not kept"); return }
        #expect(renewal.neededAction)
        #expect(failed.contains(.record(.renewalNeedsAction(renewal.row))))
        let allowed = bench.send(.keychainAccessAllowed)
        guard case .closingSession(let closing)? = bench.phase else { Issue.record("the renewal did not continue"); return }
        #expect(closing.reason == .requestedRenewal)
        #expect(allowed.sends(.stop))
    }

    /// Renewal at expiry: a path check, then a sign-in recorded as a scheduled renewal (RNW-1, RNW-4).
    @Test func expiryBeginsAScheduledRenewalAndKAISTsFirstAnswerCompletesIt() throws {
        var bench = MachineBench()
        let expiry = bench.now.addingTimeInterval(36_000)
        var status = HelperStatus.connected(startedAt: bench.now, expiresAt: expiry)
        bench.answerPoll(status)
        bench.send(.passwordRead(.read))
        bench.now = expiry
        status.transport = .stopped
        status.tunnel = nil
        status.endSession()
        let effects = bench.answerPoll(status)
        guard case .requested(let request) = bench.machine.connection, let renewal = request.renewal else {
            Issue.record("no renewal"); return
        }
        #expect(renewal.trigger == .scheduled)
        #expect(effects.addsActivityRow)
        guard case .checkingPath(let check)? = bench.phase else { Issue.record("no path check"); return }
        bench.send(.pathReported(check.id, MachineBench.goodPath))
        let signIn = try #require(bench.signIn)
        let session = SignInSession(cookie: "synthetic-cookie", lifetime: 36_000, authenticatedAt: bench.now)
        let start = bench.send(.worker(signIn.id, .session(session)))
        let startID = try #require(start.compactMap { effect -> WorkID<HelperRequestWork>? in
            if case .sendHelper(let id, .start) = effect { return id }
            return nil
        }.first)
        let connected = HelperStatus.connected(startedAt: bench.now, expiresAt: bench.now.addingTimeInterval(36_000))
        bench.send(.helperReplied(startID, .status(connected)))
        guard case .verifying(let verifying)? = bench.phase, let probe = verifying.probe.inFlight else {
            Issue.record("not verifying"); return
        }
        let done = bench.send(.kaistProbed(probe, .answer(11)))
        #expect(done.contains(.measure(.renewal(.scheduled))))
        #expect(done.contains(.record(.finish(renewal.row, .renewed, 0, completedAt: bench.now))))
        guard case .connected? = bench.phase, case .requested(let after) = bench.machine.connection else {
            Issue.record("not connected"); return
        }
        #expect(after.renewal == nil)
    }

    /// REC-4: one unanswered KAIST check changes nothing, the second in a row rebuilds the transport.
    @Test func twoUnansweredKAISTChecksInARowRebuildTheTunnel() throws {
        var bench = MachineBench()
        bench.answerPoll(.connected(startedAt: bench.now, expiresAt: bench.now.addingTimeInterval(36_000)))
        bench.send(.passwordRead(.read))
        guard case .verifying(let verifying)? = bench.phase, let first = verifying.probe.inFlight else {
            Issue.record("not verifying"); return
        }
        bench.send(.kaistProbed(first, .answer(14)))
        for answer in [nil, 12, nil] as [Double?] {
            bench.now = try #require(bench.phase?.deadline)
            let round = bench.send(.clock)
            guard let probe = round.compactMap({ effect -> WorkID<ProbeWork>? in
                if case .probeKAIST(let id, _) = effect { return id }
                return nil
            }).first else { Issue.record("no probe"); return }
            bench.send(.kaistProbed(probe, .answer(answer)))
            guard case .connected? = bench.phase else { Issue.record("left connected after one miss"); return }
        }
        bench.now = try #require(bench.phase?.deadline)
        let round = bench.send(.clock)
        let probe = try #require(round.compactMap { effect -> WorkID<ProbeWork>? in
            if case .probeKAIST(let id, _) = effect { return id }
            return nil
        }.first)
        let effects = bench.send(.kaistProbed(probe, .answer(nil)))
        #expect(effects.sends(.resume))
        #expect(bench.phase?.problem == .kaistSilent)
    }

    /// The routine check and a route comparison ask KAIST one way (`KAISTQuestion`): a server that gave no
    /// answer while the next one answered is no longer asked first, and the comparison asks the server that
    /// answered, for the time the routine check gives its first server.
    /// Checks REC-4 and STA-9.
    @Test func theComparisonAsksTheServerTheRoutineCheckFoundAnswering() throws {
        var bench = MachineBench()
        var status = HelperStatus.connected(startedAt: bench.now, expiresAt: bench.now.addingTimeInterval(36_000))
        status.tunnel?.dns = ["192.0.2.53", "192.0.2.54"]
        let first = bench.answerPoll(status) + bench.send(.passwordRead(.read))
        #expect(first.contains { effect in
            if case .probeKAIST(_, let question) = effect { return question.servers == ["192.0.2.53", "192.0.2.54"] }
            return false
        })
        guard case .verifying(let verifying)? = bench.phase, let probe = verifying.probe.inFlight,
              let sample = verifying.probe.sample else { Issue.record("not verifying"); return }
        bench.send(.pathReported(sample, MachineBench.goodPath))
        bench.send(.kaistProbed(probe, DNSCheck(attempts: [
            .init(server: "192.0.2.53", outcome: .failure(.noAnswer(seconds: 2.5))),
            .init(server: "192.0.2.54", outcome: .success(25)),
        ])))
        guard case .connected? = bench.phase else { Issue.record("not connected"); return }
        let comparison = bench.send(.compareRoutes)
        #expect(comparison.contains { effect in
            guard case .compareRoutes(_, let destination, let tunnel, let physical, let seconds) = effect else { return false }
            return destination == "192.0.2.54" && tunnel == "utun7" && physical == "en0" && seconds == 2.5
        })
        bench.now = try #require(bench.phase?.deadline)
        let round = bench.send(.clock)
        #expect(round.contains { effect in
            if case .probeKAIST(_, let question) = effect { return question.servers == ["192.0.2.54", "192.0.2.53"] }
            return false
        })
    }

    /// A result carries the identity of its work. Results of work the state no longer holds change nothing.
    @Test(arguments: ["worker", "workerEnded", "path", "probe", "stop", "consent"])
    func resultsOfFinishedWorkChangeNothing(_ kind: String) throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: false)
        let old = try #require(bench.signIn)
        bench.send(.willSleep)
        bench.send(.didWake)
        bench.send(.retryNow)
        let event: Event
        switch kind {
        case "worker":
            let session = SignInSession(cookie: "synthetic-cookie", lifetime: 36_000, authenticatedAt: bench.now)
            event = .worker(old.id, .session(session))
        case "workerEnded": event = .workerEnded(old.id)
        case "path": event = .pathReported(WorkID(value: 1), MachineBench.goodPath)
        case "probe": event = .kaistProbed(WorkID(value: 2), .answer(10))
        case "stop": event = .helperReplied(WorkID(value: 3), .refused(.operationFailed))
        default: event = .replaceOtherSession(old.id)
        }
        // Every reply is still a fact about the helper, so only the connection is compared.
        let before = bench.machine.connection
        #expect(bench.send(event).isEmpty)
        #expect(bench.machine.connection == before)
    }

    /// Disconnect ends every phase: the sign-in is cancelled and the password forgotten.
    @Test func disconnectDuringASignInStopsEverything() throws {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        let signIn = try #require(bench.signIn)
        let effects = bench.send(.disconnect(.saved))
        #expect(effects.contains(.cancelSignIn(signIn.id)))
        #expect(effects.contains(.forgetPassword))
        guard case .disconnecting(let stopping) = bench.machine.connection, let stop = stopping.stop else {
            Issue.record("not disconnecting"); return
        }
        bench.send(.helperReplied(stop, .status(.stopped)))
        #expect(bench.machine.connection == .off(Off(problem: nil)))
    }

    /// Every phase leaves by itself or on an event its work delivers: a deadline, or work in flight.
    @Test func everyWaitingPhaseHasAnExit() {
        var bench = MachineBench()
        bench.awaitCode(automatic: true)
        #expect(bench.machine.nextDeadline != nil)
        bench.send(.helperReplied(WorkID(value: 999), .unanswered))
        bench.send(.helperReplied(WorkID(value: 998), .unanswered))
        bench.send(.helperReplied(WorkID(value: 997), .unanswered))
        // After the SMS request a helper that stops answering pauses the sign-in (SGN-5).
        #expect(bench.phase == .paused(Pause(problem: .helperUnanswered, since: bench.now)))

        var blocked = MachineBench()
        blocked.startSignIn()
        for value in 900...902 { blocked.send(.helperReplied(WorkID(value: UInt64(value)), .unanswered)) }
        #expect(blocked.phase == .blocked(Blocked(problem: .helperUnanswered)))
        // The status poll continues while blocked, and the helper's answer ends the block.
        let poll = blocked.advance(to: blocked.now.addingTimeInterval(HelperLink.pollInterval))
        guard let id = blocked.request(poll, .status) else { Issue.record("no status poll while blocked"); return }
        blocked.send(.helperReplied(id, .status(.stopped)))
        guard case .checkingPath? = blocked.phase else { Issue.record("the block did not end"); return }
    }

    /// A saved Disconnect stops a transport found running at launch.
    @Test func aSavedDisconnectStopsATransportFoundAtLaunch() {
        var bench = MachineBench(requested: false)
        let effects = bench.answerPoll(.connected(startedAt: bench.now, expiresAt: bench.now.addingTimeInterval(36_000)))
        #expect(bench.request(effects, .stop) != nil)
        guard case .disconnecting = bench.machine.connection else { Issue.record("not disconnecting"); return }
    }
}
