// When the person is interrupted. Pure policy checks with a synthetic clock.
import Foundation
import Testing
@testable import KVPNCore

struct NotificationTests {
    let start = Date(timeIntervalSince1970: 10_000)

    @Test func actionNeededIsShownImmediately() {
        var policy = NotificationPolicy()
        let alert = policy.alert(state: "attention", detail: "Open Account Settings.", automaticCode: false,
                                 desired: true, online: true, now: start)
        #expect(alert?.body == "Open Account Settings.")
    }

    @Test func automaticCodeWaitIsSilentButManualCodeIsNot() {
        var policy = NotificationPolicy()
        #expect(policy.alert(state: "code", detail: "Waiting.", automaticCode: true, desired: true, online: true, now: start) == nil)
        #expect(policy.alert(state: "code", detail: "Enter it.", automaticCode: false, desired: true, online: true, now: start) != nil)
    }

    @Test func recoveryIsSilentForFiveMinutesWhileOnline() {
        var policy = NotificationPolicy()
        #expect(policy.alert(state: "recovering", detail: "Reconnecting.", automaticCode: false, desired: true,
                             online: true, now: start) == nil)
        #expect(policy.alert(state: "recovering", detail: "Reconnecting.", automaticCode: false, desired: true,
                             online: true, now: start.addingTimeInterval(299)) == nil)
        #expect(policy.alert(state: "recovering", detail: "Reconnecting.", automaticCode: false, desired: true,
                             online: true, now: start.addingTimeInterval(300))?.key == "outage")
    }

    @Test func offlineTimeDoesNotCountTowardAnOutage() {
        var policy = NotificationPolicy()
        _ = policy.alert(state: "waiting", detail: "Waiting for internet.", automaticCode: false, desired: true,
                         online: false, now: start)
        // Back online after an hour in a bag: the five minutes start now.
        #expect(policy.alert(state: "recovering", detail: "Reconnecting.", automaticCode: false, desired: true,
                             online: true, now: start.addingTimeInterval(3600)) == nil)
    }

    @Test func connectingOrDisconnectingClearsTheOutage() {
        var policy = NotificationPolicy()
        _ = policy.alert(state: "recovering", detail: "", automaticCode: false, desired: true, online: true, now: start)
        _ = policy.alert(state: "connected", detail: "", automaticCode: false, desired: true, online: true, now: start)
        #expect(policy.troubleSince == nil)
        #expect(policy.alert(state: "attention", detail: "x", automaticCode: false, desired: false, online: true, now: start) == nil)
    }
}
