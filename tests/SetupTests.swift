// Setup uses synthetic responses. No Keychain, Messages, helper or notification access occurs.
import Foundation
import Testing
@testable import KVPNCore

struct SetupTests {
    @Test func aFailedOrIncompatibleHelperCheckNeverLooksHealthy() {
        for response: [String: Any]? in [nil, [:], ["error": "unavailable"], ["protocol": 999, "running": false]] {
            let controller = Controller(settings: AccountSettings(username: "example"), observesSystem: false)
            let checks = SetupChecks(account: { _ in true }, helper: { $0(response) },
                                     codes: { $0(["ready": true]) }, notifications: { $0(.off) })
            let model = SetupModel(controller: controller, checks: checks)
            var finished = 0
            model.checked = { finished += 1 }
            model.refresh()
            #expect(model.helper.state == .needed)
            #expect(model.missing != nil)
            #expect(finished == 1)
        }
    }

    @Test func deniedNotificationsDoNotBlockCompletedSetup() {
        let controller = Controller(settings: AccountSettings(username: "example"), observesSystem: false)
        let checks = SetupChecks(account: { _ in true },
                                 helper: { $0(["protocol": 1, "phase": "stopped", "running": false, "session_available": false]) },
                                 codes: { $0(["ready": true]) }, notifications: { $0(.off) })
        let model = SetupModel(controller: controller, checks: checks)
        model.refresh()
        #expect(model.readyToConnect)
        #expect(model.missing == nil)
        #expect(model.status.action(for: .alerts)?.title == "Notification Settings…")
    }

    @Test func installationNoticeIsConsumedOnce() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("installation-complete")
        try FileManager.default.createDirectory(at: marker, withIntermediateDirectories: false)
        #expect(InstallationNotice.consume(in: directory.path))
        #expect(!InstallationNotice.consume(in: directory.path))
    }

    @Test func repeatedChecksCoalesceWithoutMixingAsynchronousResults() {
        var helpers: [([String: Any]?) -> Void] = []
        var codes: [([String: Any]) -> Void] = []
        var notifications: [(AlertAvailability) -> Void] = []
        let checks = SetupChecks(account: { _ in true }, helper: { helpers.append($0) },
                                 codes: { codes.append($0) }, notifications: { notifications.append($0) })
        let controller = Controller(settings: AccountSettings(username: "example"), observesSystem: false)
        let model = SetupModel(controller: controller, checks: checks)
        var finished = 0
        model.checked = { finished += 1 }
        model.refresh()
        model.refresh()
        model.refresh()
        #expect(helpers.count == 1)
        helpers[0](nil)
        codes[0](["ready": false, "reason": "database", "message": "Messages database unavailable."])
        #expect(finished == 0)
        notifications[0](.off)
        #expect(helpers.count == 2)
        #expect(finished == 0)
        helpers[1](["protocol": 1, "phase": "stopped", "running": false, "session_available": false])
        codes[1](["ready": true])
        notifications[1](.enabled)
        #expect(finished == 1)
        #expect(model.readyToConnect)
    }

    @Test func unreadableMessagesOffersGuidanceWithoutBlockingConnect() {
        for reason in ["permission", "no-messages", "no-sender", "ambiguous", "database", "unexpected"] {
            let controller = Controller(settings: AccountSettings(username: "example"), observesSystem: false)
            let checks = SetupChecks(account: { _ in true },
                helper: { $0(["protocol": 1, "phase": "stopped", "running": false, "session_available": false]) },
                codes: { $0(["ready": false, "reason": reason, "message": "Explanation for this failure."]) },
                notifications: { $0(.enabled) })
            let model = SetupModel(controller: controller, checks: checks)
            model.refresh()
            #expect(model.codes.state == .needed)
            #expect(model.codes.detail == "Explanation for this failure.")
            #expect(model.readyToConnect)
            #expect(model.missing == nil)
        }
    }

    @Test func firstAccountSaveReturnsToSetupWithoutStartingAuthentication() throws {
        let fixture = ControllerFixture()
        fixture.initial = AccountSettings()
        var savedUser = ""
        let checks = SetupChecks(account: { $0 == savedUser }, helper: { $0(fixture.helper) },
            codes: { $0(["reason": "no-sender", "message": "No previous KVPN message."]) }, notifications: { $0(.notRequested) })
        let model = SetupModel(controller: fixture.controller, checks: checks, storePassword: { _, name in savedUser = name })
        model.refresh()
        #expect(!model.readyToConnect)
        model.account.action?()
        #expect(model.tab == "account")
        try model.saveAccount(username: " example ", password: "test-password", realm: "KAIST Members")
        #expect(model.tab == "setup")
        #expect(model.readyToConnect)
        #expect(fixture.saved.username == "example")
        #expect(!fixture.saved.desired)
        #expect(fixture.authentication.starts == 0)
    }
}
