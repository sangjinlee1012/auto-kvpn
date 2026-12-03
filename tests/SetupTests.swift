// Setup uses synthetic responses. No Keychain, Messages, helper or notification access occurs.
import Foundation
import Testing
import UserNotifications
@testable import KVPNCore

struct SetupTests {
    @Test func aFailedOrIncompatibleHelperCheckNeverLooksHealthy() {
        for response: [String: Any]? in [nil, [:], ["error": "unavailable"], ["protocol": 999, "running": false]] {
            let controller = Controller(settings: AccountSettings(username: "example"), observesSystem: false)
            let checks = SetupChecks(account: { _ in true }, helper: { $0(response) },
                                     codes: { $0(["ready": true]) }, notifications: { $0(.denied) })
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
                                 codes: { $0(["ready": true]) }, notifications: { $0(.denied) })
        let model = SetupModel(controller: controller, checks: checks)
        model.refresh()
        #expect(model.complete)
        #expect(model.missing == nil)
    }

    @Test func repeatedChecksCoalesceWithoutMixingAsynchronousResults() {
        var helpers: [([String: Any]?) -> Void] = []
        var codes: [([String: Any]) -> Void] = []
        var notifications: [(UNAuthorizationStatus) -> Void] = []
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
        notifications[0](.denied)
        #expect(helpers.count == 2)
        #expect(finished == 0)
        helpers[1](["protocol": 1, "phase": "stopped", "running": false, "session_available": false])
        codes[1](["ready": true])
        notifications[1](.authorized)
        #expect(finished == 1)
        #expect(model.complete)
    }

    @Test func unreadableMessagesAndUnknownFailuresKeepSetupIncomplete() {
        for reason in ["permission", "no-messages", "no-sender", "ambiguous", "database", "unexpected"] {
            let controller = Controller(settings: AccountSettings(username: "example"), observesSystem: false)
            let checks = SetupChecks(account: { _ in true }, helper: { $0(nil) },
                codes: { $0(["ready": false, "reason": reason, "message": "Explanation for this failure."]) },
                notifications: { $0(.authorized) })
            let model = SetupModel(controller: controller, checks: checks)
            model.refresh()
            #expect(model.codes.state == .needed)
            #expect(model.codes.detail == "Explanation for this failure.")
        }
    }
}
