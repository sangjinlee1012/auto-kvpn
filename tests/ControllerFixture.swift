// The real controller with every boundary to the system replaced: a synthetic clock, path check, KAIST probe,
// sign-in worker, Keychain, preferences, helper and traffic counters. Tests that need a controller build it here,
// so none reaches the installed helper, the network, the Keychain or the developer's preferences.
import AppKit
@testable import KVPNCore

final class FakeAuthentication: AuthenticationSession {
    var starts = 0
    var confirmations = 0
    var submitted = 0
    var cancellations = 0
    var event: (([String: Any]) -> Void)?
    var note: ((String) -> Void)?
    /// The settings of the last start, which carry the Automatic SMS setting to the worker.
    var settings: AccountSettings?
    func start(settings: AccountSettings, password: String, expiresAt: Date,
               event: @escaping ([String: Any]) -> Void, note: @escaping (String) -> Void) throws {
        starts += 1
        self.settings = settings
        self.event = event
        self.note = note
    }
    func submit(code: String) throws { submitted += 1 }
    func confirmReplacement() throws { confirmations += 1 }
    func cancel() { cancellations += 1 }
}

extension Array where Element == HelperRequest {
    /// How many tunnel starts were sent, whatever their session.
    var starts: Int { filter { if case .start = $0 { return true }; return false }.count }
}

final class ControllerFixture {
    let authentication = FakeAuthentication()
    var now = Date(timeIntervalSince1970: 10_000)
    var saved = AccountSettings()
    /// Every request sent to the fake helper, in order.
    var requests: [HelperRequest] = []
    var helperBackend: ((HelperRequest) -> HelperReply)?
    /// The fake helper's status, which tests change to model the real helper's states.
    var helper = HelperStatus.stopped
    /// Set to model a helper of another protocol version.
    var incompatibleHelper: FormatVersion?
    var delayedLogout = false
    var passwordError: Error?
    var passwordReads = 0
    var saveError: Error?
    var network: NetworkObservation? = NetworkObservation(service: "Wi-Fi", interface: "en0", address: "192.0.2.10",
                                                          dnsServers: ["192.0.2.1"])
    var internet: InternetObservation? = .reachable(milliseconds: 9)
    var server: ServerObservation? = .reachable(milliseconds: 8)
    var pathChecks = 0
    /// How long each path check takes on the synthetic clock.
    var pathCheckDuration: TimeInterval = 0
    /// Answers of the KAIST probe, consumed in order. After the list KAIST answers in 10 ms, as through a
    /// healthy tunnel, because the clock runs a check whenever a test moves it past one.
    var kaistAnswers: [Double?] = [10]
    var deferredHelpers = false
    var helperReplies: [(HelperRequest, HelperReply, (HelperReply) -> Void)] = []
    var deferredPaths = false
    var pathReplies: [(PathReport) -> Void] = []
    var deferredProbes = false
    var probeReplies: [(DNSCheck) -> Void] = []
    var comparisons: [(server: String, tunnel: String, physical: String, seconds: TimeInterval)] = []
    var comparisonReplies: [(ProbeOutcome, ProbeOutcome) -> Void] = []
    var activityChanges: [ActivityChange] = []
    var initial: AccountSettings
    lazy var controller = Controller(settings: initial,
        authentication: authentication, save: {
            if let error = self.saveError { throw error }
            self.saved = $0
        },
        password: { _ in
            self.passwordReads += 1
            if let error = self.passwordError { throw error }
            return "synthetic"
        },
        now: { self.now }, observesSystem: false,
        helperRequest: { request, completion in
            self.requests.append(request)
            if let backend = self.helperBackend { completion(backend(request)); return }
            switch request {
            case .stop:
                self.helper = .stopped
                if self.delayedLogout { self.helper.transport = .stopping(TransportID(startedAt: self.now)) }
            case .resume:
                self.helper.transport = .starting(self.helper.transport.id ?? TransportID(startedAt: self.now))
            case .start(let grant):
                self.helper = .connected(startedAt: self.now, expiresAt: self.now.addingTimeInterval(grant.lifetime))
            default: break
            }
            let reply = self.incompatibleHelper.map { HelperReply.incompatible(found: $0) } ?? .status(self.helper)
            if self.deferredHelpers { self.helperReplies.append((request, reply, completion)) }
            else { completion(reply) }
        },
        checkPath: { completion in
            self.pathChecks += 1
            self.now.addTimeInterval(self.pathCheckDuration)
            if self.deferredPaths { self.pathReplies.append(completion) }
            else { completion(PathReport(network: self.network, internet: self.internet, server: self.server)) }
        },
        probeKAIST: { _, _, completion in
            if self.deferredProbes { self.probeReplies.append(completion) }
            else { completion(.answer(self.kaistAnswers.isEmpty ? 10 : self.kaistAnswers.removeFirst())) }
        },
        compareRouteDelays: { server, tunnel, physical, seconds, completion in
            self.comparisons.append((server, tunnel, physical, seconds))
            self.comparisonReplies.append(completion)
        }, recordActivity: { self.activityChanges.append($0) },
        // Fixed counters, so no test reads a real interface, such as the tunnel of the Mac the tests run on.
        traffic: { _ in (received: 2048, sent: 1024) })

    /// A fixture whose controller starts from `settings`.
    init(settings: AccountSettings = AccountSettings(username: "synthetic", realm: "KAIST Members")) {
        initial = settings
    }

    /// Replace Other Session for the consent the panel shows, or Sign In Again after it expired, as the panel's
    /// one button does.
    func confirmReplacement() {
        let display = controller.display
        if let signIn = display.consentSignIn { controller.replaceOtherSession(signIn) }
        else if display.actions.contains(.signInAgain) { controller.signInAgain() }
    }

    /// Wait out a scheduled attempt, then let the controller look again.
    func advance(_ seconds: TimeInterval) {
        now.addTimeInterval(seconds)
        controller.refresh()
    }

    /// Run the next KAIST check through the tunnel: move the clock to when it is due and fire the timer.
    func measure() {
        if let due = controller.machine.requestedPhase?.deadline, due > now { now = due }
        controller.timerFired()
    }

    func sessionEvent(authenticatedAt: Date? = nil) -> [String: Any] {
        ["event": "session", "cookie": "synthetic-cookie", "lifetime": 36_000.0,
         "authenticated_at": (authenticatedAt ?? now).timeIntervalSince1970]
    }

    func deliverSession(authenticatedAt: Date? = nil) {
        authentication.event?(sessionEvent(authenticatedAt: authenticatedAt))
    }

    /// A tunnel adopted from an earlier run of the app, such as after an upgrade. It expires at 46 000 s.
    func adoptConnectedSession() {
        initial.desired = true
        helper = .connected(startedAt: Date(timeIntervalSince1970: 10_000), expiresAt: Date(timeIntervalSince1970: 46_000))
        controller.refresh()
    }

    /// KAIST ends the session at its reported expiry and OpenConnect closes on its own. The helper keeps
    /// reporting the expiry of the session that ended.
    func endSessionAtExpiry() {
        now = helper.session.times!.expiresAt
        helper.transport = .stopped
        helper.endSession()
        controller.refresh()
    }
}

extension HandOff {
    /// A hand-off with no window to bring back and no log, so a test's Keychain or administrator step neither
    /// activates the test process nor writes to the system log.
    static let none = HandOff(keyWindow: { nil }, log: nil)
}
