// A connection machine with a requested connection and a clock a test moves by hand, with the steps that bring it
// to a phase, for the tests that check a machine without a runner. Nothing here runs a timer or a callback.
import Foundation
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
        send(.worker(signIn.id, .requestingCode))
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
        send(.worker(signIn.id, .requestingCode))
        send(.worker(signIn.id, .consentNeeded(deadline: deadline)))
    }

    static let goodPath = PathReport(
        network: NetworkObservation(service: "Wi-Fi", interface: "en0", address: "192.0.2.10", dnsServers: ["192.0.2.1"]),
        internet: .reachable(milliseconds: 9), server: .reachable(milliseconds: 8))
}
