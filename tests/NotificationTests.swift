// Notification policy and request isolation. Tests never deliver a real alert.
import Foundation
import Testing
import UserNotifications
@testable import KVPNCore

struct NotificationTests {
    let start = Date(timeIntervalSince1970: 10_000)
    let account = Problem.keychain(.missing)
    let noInternet = Problem.internetUnreachable(service: "Wi-Fi")
    let offline = Problem.noNetwork

    /// Checks PRG-3 and STA-4.
    @Test func actionRequiredIsShownImmediately() {
        var policy = NotificationPolicy()
        let alert = policy.alert(connection: .actionRequired, message: account.sentence, problem: account, requested: true, now: start)
        #expect(alert?.body == "No KAIST password is saved. Save it in Account Settings.")
        #expect(alert?.title == "Auto KVPN: action required")
    }

    @Test func aSessionAlertFollowsThePendingAndExpiredActions() {
        var policy = NotificationPolicy()
        let deadline = start.addingTimeInterval(120)
        let pending = Problem.signIn(.consentNeeded)
        let alert = policy.alert(connection: .actionRequired, message: pending.sentence, problem: pending, requested: true, now: start,
                                 confirmationDeadline: deadline)
        #expect(alert?.title == "Auto KVPN needs confirmation")
        #expect(alert?.body.contains("Confirm by") == true)
        #expect(policy.alert(connection: .actionRequired, message: pending.sentence, problem: pending, requested: true, now: deadline,
                             confirmationDeadline: deadline) == nil)
        let expired = Problem.signIn(.consentExpired)
        let next = policy.alert(connection: .actionRequired, message: expired.sentence, problem: expired, requested: true, now: deadline)
        #expect(next?.body == "Open Auto KVPN and choose Sign In Again.")
        #expect(next?.key != alert?.key)
    }

    @Test func enabledNotificationsCanStillBeQuietOrOff() {
        #expect(AlertAvailability(authorization: .authorized, showsBanners: false, listsAlerts: true) == .quiet)
        #expect(AlertAvailability(authorization: .authorized, showsBanners: false, listsAlerts: false) == .off)
        #expect(AlertAvailability(authorization: .authorized, showsBanners: true, listsAlerts: false) == .enabled)
        #expect(AlertAvailability(authorization: .notDetermined, showsBanners: false, listsAlerts: false) == .notRequested)
    }

    @Test func aQuietTestLeavesTheCurrentConnectionAlertAndItsResultAlone() throws {
        var cleared: [String] = []
        var requests: [UNNotificationRequest] = []
        var completions: [(Bool) -> Void] = []
        let sender = Notifier(clearRequests: { cleared.append($0) }, schedule: { request, complete in
            requests.append(request)
            completions.append(complete)
        })
        let finding = Alert(key: "example", title: "Connection needs attention", body: "Check status.")
        var connectionResult: String?
        var testAccepted: Bool?
        sender.show(finding, availability: .enabled) { connectionResult = $0 }
        sender.sendTest(availability: .quiet) { testAccepted = $0 }
        let connection = try #require(requests.first)
        let test = try #require(requests.last)
        #expect(connection.identifier != test.identifier)
        #expect(cleared.last == test.identifier)
        #expect(connection.content.sound != nil)
        #expect(test.content.sound == nil)

        sender.show(finding, availability: .enabled) { connectionResult = $0 }
        #expect(requests.count == 2)
        completions.last?(true)
        completions.first?(true)
        #expect(testAccepted == true)
        #expect(connectionResult == "macOS accepted the Auto KVPN alert.")
    }

    /// Checks STA-4.
    @Test func aNetworkFindingWaitsForItsDelay() {
        var policy = NotificationPolicy()
        #expect(policy.alert(connection: .waiting, message: "Wi-Fi has no internet.", problem: noInternet, requested: true, now: start) == nil)
        #expect(policy.alert(connection: .waiting, message: "Wi-Fi has no internet.", problem: noInternet, requested: true,
                             now: start.addingTimeInterval(59)) == nil)
        #expect(policy.alert(connection: .waiting, message: "Wi-Fi has no internet.", problem: noInternet, requested: true,
                             now: start.addingTimeInterval(60))?.body == "Wi-Fi has no internet.")
    }

    @Test func connectingWithoutACauseIsSilentForFiveMinutes() {
        var policy = NotificationPolicy()
        #expect(policy.alert(connection: .connecting, message: "Reconnecting.", problem: nil, requested: true, now: start) == nil)
        #expect(policy.alert(connection: .connecting, message: "Reconnecting.", problem: nil, requested: true,
                             now: start.addingTimeInterval(299)) == nil)
        #expect(policy.alert(connection: .connecting, message: "Reconnecting.", problem: nil, requested: true,
                             now: start.addingTimeInterval(300))?.key == "outage")
    }

    /// Checks STA-4.
    @Test func timeWithoutAnyNetworkIsNeverAnOutage() {
        var policy = NotificationPolicy()
        #expect(policy.alert(connection: .waiting, message: "", problem: offline, requested: true, now: start) == nil)
        // Back on a network after an hour in a bag: the five minutes start now.
        #expect(policy.alert(connection: .connecting, message: "", problem: nil, requested: true,
                             now: start.addingTimeInterval(3600)) == nil)
    }

    @Test func connectedOrDisconnectedClearsEverything() {
        var policy = NotificationPolicy()
        _ = policy.alert(connection: .connecting, message: "", problem: nil, requested: true, now: start)
        _ = policy.alert(connection: .connected, message: "", problem: nil, requested: true, now: start)
        #expect(policy.troubleSince == nil)
        #expect(policy.alert(connection: .actionRequired, message: "", problem: account, requested: false, now: start) == nil)
    }
}
