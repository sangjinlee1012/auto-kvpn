// Exercise the real controller with a synthetic clock, authentication and helper. No system changes.
import Foundation
import Testing
@testable import KVPNCore

final class FakeAuthentication: AuthenticationSession {
    var starts = 0
    var cancellations = 0
    var event: (([String: Any]) -> Void)?
    func start(settings: AccountSettings, password: String, event: @escaping ([String: Any]) -> Void) throws {
        starts += 1
        self.event = event
    }
    func submit(code: String) throws {}
    func cancel() { cancellations += 1 }
}

final class ControllerFixture {
    let authentication = FakeAuthentication()
    var now = Date(timeIntervalSince1970: 10_000)
    var saved = AccountSettings()
    var operations: [String] = []
    var helper: [String: Any] = ["running": false, "session_available": false, "phase": "stopped"]
    var passwordError: Error?
    lazy var controller = Controller(settings: AccountSettings(username: "synthetic", realm: "KAIST Members"),
        authentication: authentication, save: { self.saved = $0 }, password: { _ in if let error = self.passwordError { throw error }; return "synthetic" },
        now: { self.now }, observesSystem: false,
        helperRequest: { body, completion in
            let operation = body["operation"] as! String
            self.operations.append(operation)
            if operation == "stop" { self.helper = ["running": false, "session_available": false, "phase": "stopped"] }
            if operation == "resume" { self.helper["running"] = true; self.helper["phase"] = "connecting" }
            if operation == "start" {
                self.helper = ["running": true, "session_available": true, "phase": "connected",
                               "expires_at": self.now.addingTimeInterval(36_000).timeIntervalSince1970]
            }
            completion(self.helper)
        })
}

struct ControllerTests {
    @Test func offlineConnectPreservesIntentWithoutStartingAuthentication() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        #expect(fixture.saved.desired)
        #expect(fixture.controller.state == "waiting")
        #expect(fixture.authentication.starts == 0)
        fixture.controller.networkChanged(true)
        fixture.now.addTimeInterval(2)
        fixture.controller.refresh()
        #expect(fixture.authentication.starts == 1)
    }

    @Test func unreadableMessagesOffersTheMatchingSettingUntilTheCodeTimesOut() {
        let fixture = ControllerFixture()
        fixture.controller.networkChanged(true)
        fixture.controller.connect()
        fixture.authentication.event?(["event": "code", "automatic": false, "reason": "permission",
                                       "message": "Turn on Auto KVPN in Full Disk Access."])
        #expect(fixture.controller.state == "code")
        #expect(fixture.controller.detail == "Turn on Auto KVPN in Full Disk Access.")
        #expect(fixture.controller.status()["action"] as? String == "full-disk-access")
        fixture.authentication.event?(["event": "error", "kind": "code", "reason": "permission",
                                       "message": "No verification code arrived within two minutes."])
        #expect(fixture.controller.state == "attention")
        #expect(fixture.controller.action == .fullDiskAccess)
    }

    @Test func missingPasswordPointsToAccountSettings() {
        let fixture = ControllerFixture()
        fixture.passwordError = KVPNError.message("No KAIST password is saved.")
        fixture.controller.networkChanged(true)
        fixture.controller.connect()
        #expect(fixture.controller.state == "attention")
        #expect(fixture.controller.action == .account)
        #expect(fixture.authentication.starts == 0)
    }

    @Test func repeatedConnectDoesNotOverlapAuthentication() {
        let fixture = ControllerFixture()
        fixture.controller.networkChanged(true)
        fixture.controller.connect()
        fixture.controller.connect()
        fixture.controller.refresh()
        #expect(fixture.authentication.starts == 1)
    }

    @Test func stopRejectsLateAuthenticationResultAndStaysStoppedOnNetworkChange() {
        let fixture = ControllerFixture()
        fixture.controller.networkChanged(true)
        fixture.controller.connect()
        fixture.controller.disconnect()
        fixture.authentication.event?(["event": "session", "cookie": "synthetic-cookie", "lifetime": 36000.0])
        fixture.controller.networkChanged(false)
        fixture.controller.networkChanged(true)
        fixture.controller.refresh()
        #expect(!fixture.saved.desired)
        #expect(fixture.controller.state == "off")
        #expect(!fixture.operations.contains("start"))
    }

    @Test func existingSessionIsResumedBeforeRequestingAnotherCode() {
        let fixture = ControllerFixture()
        fixture.helper["session_available"] = true
        fixture.controller.networkChanged(true)
        fixture.controller.connect()
        #expect(fixture.operations.contains("resume"))
        #expect(fixture.authentication.starts == 0)
    }

    @Test func expiryStopsTheOldSessionThenSignsInAgain() {
        let fixture = ControllerFixture()
        fixture.helper = ["running": true, "session_available": false, "phase": "connected", "expires_at": 9999.0]
        fixture.controller.networkChanged(true)
        fixture.controller.connect()
        #expect(fixture.operations.contains("stop"))
        #expect(fixture.saved.desired)
        fixture.now.addTimeInterval(2)
        fixture.controller.refresh()
        #expect(fixture.authentication.starts == 1)
    }

    @Test func accountFailurePausesWithoutClearingIntentOrAutomaticallyRetrying() {
        let fixture = ControllerFixture()
        fixture.controller.networkChanged(true)
        fixture.controller.connect()
        fixture.authentication.event?(["event": "error", "kind": "account", "message": "Correct the password."])
        fixture.now.addTimeInterval(30)
        fixture.controller.refresh()
        #expect(fixture.controller.state == "attention")
        #expect(fixture.saved.desired)
        #expect(fixture.authentication.starts == 1)
    }

    @Test func persistedSignInLimitSurvivesRetryAndNetworkChanges() {
        let fixture = ControllerFixture()
        fixture.controller.settings.signIns = [fixture.now, fixture.now, fixture.now]
        fixture.controller.networkChanged(true)
        fixture.controller.connect()
        fixture.controller.retryNow()
        fixture.controller.networkChanged(false)
        fixture.controller.networkChanged(true)
        fixture.now.addTimeInterval(30)
        fixture.controller.refresh()
        #expect(fixture.authentication.starts == 0)
        fixture.now.addTimeInterval(3600)
        fixture.controller.refresh()
        #expect(fixture.authentication.starts == 1)
    }

    @Test func helperRejectsCommandsAndUnprivilegedNetworkHooksWithoutEffects() {
        let system = FakeNetwork()
        let helper = Helper(network: NetworkConfiguration(system: system))
        for body: [String: Any] in [["operation": "shell", "command": "example"],
                                   ["operation": "start", "cookie": "synthetic-cookie", "lifetime": 36000.0, "script": "example"],
                                   ["operation": "network", "values": ["reason": "connect", "VPNPID": "1"]]] {
            #expect(helper.handle(body, peer: 501)["error"] != nil)
        }
        #expect(system.commands.isEmpty)
        #expect(helper.handle(["operation": "status"], peer: 501)["network_error"] as? String == "")
    }
}
