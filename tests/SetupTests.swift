// Setup uses synthetic responses. No Keychain, Messages, helper or notification access occurs.
import Foundation
import Testing
@testable import KVPNCore

struct SetupTests {
    @Test func keychainAuthorizationRefreshesAccountReadinessWhileOtherChecksArePending() throws {
        let fixture = ControllerFixture()
        var authorized = false
        var helpers: [([String: Any]?) -> Void] = []
        let checks = SetupChecks(account: { _ in authorized }, helper: { helpers.append($0) },
                                 codes: { $0(["ready": true]) }, notifications: { $0(.enabled) })
        let model = SetupModel(controller: fixture.controller, checks: checks, authorizePassword: { _ in
            authorized = true
            return "synthetic"
        })
        model.refresh()
        #expect(model.account.state == .needed)
        try model.allowKeychainAccess()
        #expect(model.account.state == .done)
        #expect(helpers.count == 1)
        helpers.removeFirst()(fixture.helper)
        #expect(helpers.count == 1)
        helpers.removeFirst()(fixture.helper)
        #expect(model.account.state == .done)
        #expect(model.readyToConnect)
        #expect(fixture.authentication.starts == 0)
    }

    @Test func explicitKeychainAuthorizationUsesTheSavedAccountAndPreservesItsTunnel() throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        let before = fixture.operations
        var authorized = false
        let checks = SetupChecks(account: { _ in authorized }, helper: { $0(fixture.helper) },
                                 codes: { $0(["ready": true]) }, notifications: { $0(.enabled) })
        let model = SetupModel(controller: fixture.controller, checks: checks, authorizePassword: { name in
            #expect(name == "synthetic")
            authorized = true
            return "synthetic"
        })
        model.refresh()
        #expect(!model.readyToConnect)
        try model.allowKeychainAccess()
        #expect(model.readyToConnect)
        #expect(fixture.operations == before)
        #expect(fixture.controller.connection == .connected)
    }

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

    @Test func notificationTestUsesTheCurrentDeliveryModeWithoutTouchingTheTunnel() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.connection == .connected)
        let operationsBeforeTest = fixture.operations
        var availability = AlertAvailability.enabled
        var submitted: [AlertAvailability] = []
        var complete: ((Bool) -> Void)?
        let checks = SetupChecks(account: { _ in true }, helper: { $0(fixture.helper) }, codes: { $0([:]) },
                                 notifications: { $0(availability) })
        let model = SetupModel(controller: fixture.controller, checks: checks, sendTestAlert: { style, completion in
            submitted.append(style)
            complete = completion
        })
        model.refresh()
        availability = .quiet
        model.sendTestNotification()
        model.sendTestNotification()
        #expect(submitted == [.quiet])
        #expect(model.testNotification == .sending)
        #expect(model.alertAvailability == .quiet)
        complete?(true)
        #expect(model.testNotification == .quietAccepted)

        availability = .enabled
        model.sendTestNotification()
        #expect(submitted == [.quiet, .enabled])
        complete?(false)
        #expect(model.testNotification == .failed)

        model.sendTestNotification()
        availability = .off
        model.refresh()
        complete?(true)
        #expect(model.testNotification == .acceptedWithChangedSettings)

        #expect(fixture.controller.connection == .connected)
        #expect(fixture.operations == operationsBeforeTest)
        #expect(fixture.authentication.starts == 1)
    }

    @Test func notificationTestChecksPermissionAgainAndUpdatesSetup() throws {
        var readings: [(AlertAvailability) -> Void] = []
        var sent = false
        let checks = SetupChecks(helper: { $0(nil) }, codes: { $0([:]) }, notifications: { readings.append($0) })
        let model = SetupModel(controller: Controller(settings: AccountSettings(), observesSystem: false), checks: checks,
                               sendTestAlert: { _, _ in sent = true })
        model.refresh()
        try #require(readings.last)(.enabled)
        model.refresh()
        let oldRefresh = try #require(readings.last)
        model.sendTestNotification()
        try #require(readings.last)(.off)
        oldRefresh(.enabled)
        #expect(!sent)
        #expect(model.alertAvailability == .off)
        #expect(model.testNotification == .unavailable)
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
