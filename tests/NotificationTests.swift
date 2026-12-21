// Notification policy and request isolation. Tests never deliver a real alert.
import Foundation
import Testing
import UserNotifications
@testable import KVPNCore

struct NotificationTests {
    let start = DisplayTests.now
    let account = Phase.needsKeychainPermission(KeychainWait(problem: .missing, then: .signIn))
    let noInternet = Phase.waiting(Waiting(problem: .internetUnreachable(service: "Wi-Fi"), retryAt: nil))
    let offline = Phase.waiting(Waiting(problem: .noNetwork, retryAt: nil))
    let reconnecting = Phase.startingTunnel(TunnelStart(request: nil))
    let connected = Phase.connected(DisplayTests.up)

    /// What the panel shows in `phase`, during the renewal of Activity row `renewal` when one is given.
    func display(_ phase: Phase, renewal: UUID? = nil, at now: Date? = nil) -> Display {
        Display(DisplayTests.machine(phase, renewal: renewal), at: now ?? start)
    }

    @Test func actionRequiredIsShownImmediately() {
        var policy = NotificationPolicy()
        let alert = policy.alert(display(account), requested: true, now: start)
        #expect(alert?.body == "No KAIST password is saved. Save it in Account Settings.")
        #expect(alert?.title == "Auto KVPN: action required")
    }

    /// A working tunnel whose renewal will need Keychain access alerts at once, with the renewal it stops, and the
    /// same alert stays while the warning does, so it is sent once. Access allowed clears it.
    @Test func aConnectedKeychainWarningAlertsOnce() {
        var policy = NotificationPolicy()
        var machine = DisplayTests.machine(connected)
        guard case .requested(var request) = machine.connection else { Issue.record("not requested"); return }
        request.credential = .unavailable(.denied(-25337))
        machine.connection = .requested(request)
        let alert = policy.alert(Display(machine, at: start), requested: true, now: start)
        #expect(alert?.title == "Auto KVPN: action required")
        #expect(alert?.body.hasPrefix("The renewal at ") == true)
        let later = start.addingTimeInterval(3600)
        #expect(policy.alert(Display(machine, at: later), requested: true, now: later) == alert)
        #expect(policy.alert(display(connected, at: later), requested: true, now: later) == nil)
    }

    @Test func aSessionAlertFollowsThePendingAndExpiredActions() {
        var policy = NotificationPolicy()
        let deadline = DisplayTests.codeDeadline
        let pending = DisplayTests.signingIn(.awaitingConsent(Consent(deadline: deadline)))
        let alert = policy.alert(display(pending), requested: true, now: start)
        #expect(alert?.title == "Auto KVPN needs confirmation")
        #expect(alert?.body.contains("Confirm by") == true)
        #expect(policy.alert(display(pending, at: deadline), requested: true, now: deadline) == nil)
        let expired = Phase.paused(Pause(problem: .signIn(.consentExpired), since: deadline))
        let next = policy.alert(display(expired, at: deadline), requested: true, now: deadline)
        #expect(next?.body == "Open Auto KVPN and choose Sign In Again.")
        #expect(next?.key != alert?.key)
    }

    /// A renewal is announced once, by its own alert, which stays while the renewal makes progress and clears when
    /// it is connected again.
    @Test func aRenewalIsAnnouncedOnceAndClearedWhenConnected() {
        var policy = NotificationPolicy()
        let row = UUID()
        let announcement = policy.alert(display(reconnecting, renewal: row), requested: true, now: start)
        #expect(announcement == Alert(key: "renewal:" + row.uuidString, title: "KVPN is renewing",
                                      body: "Renewing the KVPN session. About a minute offline."))
        // Progress, and a network finding still inside its delay, keep the same alert, so nothing is shown again.
        let later = start.addingTimeInterval(30)
        #expect(policy.alert(display(DisplayTests.signingIn(.started), renewal: row, at: later), requested: true, now: later)
                == announcement)
        #expect(policy.alert(display(noInternet, renewal: row, at: later), requested: true, now: later) == announcement)
        // Ten minutes of renewing is still the announcement, never the outage alert.
        let slow = start.addingTimeInterval(600)
        #expect(policy.alert(display(reconnecting, renewal: row, at: slow), requested: true, now: slow) == announcement)
        #expect(policy.alert(display(connected, at: slow), requested: true, now: slow) == nil)
        // The next renewal is announced again.
        let next = UUID()
        #expect(policy.alert(display(reconnecting, renewal: next, at: slow), requested: true, now: slow)?.key
                == "renewal:" + next.uuidString)
    }

    /// A second alert comes only when the renewal needs action, and replaces the announcement for good.
    @Test func aRenewalAlertsAgainOnlyWhenItNeedsAction() {
        var policy = NotificationPolicy()
        let row = UUID()
        _ = policy.alert(display(reconnecting, renewal: row), requested: true, now: start)
        let typed = DisplayTests.signingIn(.awaitingCode(DisplayTests.codeWait(.manual(unreadable: nil))))
        let action = policy.alert(display(typed, renewal: row), requested: true, now: start)
        #expect(action?.title == "Auto KVPN: action required")
        #expect(action?.body == Problem.signIn(.codeNeeded(unreadable: nil)).sentence)
        // Back to progress after the code: the announcement is not repeated.
        #expect(policy.alert(display(DisplayTests.signingIn(.finishing(after: .code)), renewal: row), requested: true,
                             now: start) == nil)
    }

    @Test func emailNotificationIdentifiesTheChannelAndKeepsOneDeadline() throws {
        var policy = NotificationPolicy()
        let phase = DisplayTests.signingIn(.awaitingCode(DisplayTests.codeWait(.manual(unreadable: nil))))
        let first = policy.alert(display(phase), requested: true, now: start, email: true)
        let email = try #require(first)
        #expect(email.title == "KAIST email code")
        #expect(email.body.contains(ReadingFormat.time(DisplayTests.codeDeadline, relativeTo: start, seconds: true)))
        let later = start.addingTimeInterval(20)
        #expect(policy.alert(display(phase, at: later), requested: true, now: later, email: true) == email)
        #expect(policy.alert(display(phase), requested: false, now: later, email: true) == nil)
        #expect(policy.alert(display(connected), requested: true, now: later, email: true) == nil)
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

    @Test func aNetworkFindingWaitsForItsDelay() {
        var policy = NotificationPolicy()
        let sentence = Problem.internetUnreachable(service: "Wi-Fi").sentence
        #expect(policy.alert(display(noInternet), requested: true, now: start) == nil)
        let early = start.addingTimeInterval(59)
        #expect(policy.alert(display(noInternet, at: early), requested: true, now: early) == nil)
        let due = start.addingTimeInterval(60)
        #expect(policy.alert(display(noInternet, at: due), requested: true, now: due)?.body == sentence)
    }

    @Test func connectingWithoutACauseIsSilentForFiveMinutes() {
        var policy = NotificationPolicy()
        #expect(policy.alert(display(reconnecting), requested: true, now: start) == nil)
        let early = start.addingTimeInterval(299)
        #expect(policy.alert(display(reconnecting, at: early), requested: true, now: early) == nil)
        let due = start.addingTimeInterval(300)
        #expect(policy.alert(display(reconnecting, at: due), requested: true, now: due)?.key == "outage")
    }

    @Test func timeWithoutAnyNetworkIsNeverAnOutage() {
        var policy = NotificationPolicy()
        #expect(policy.alert(display(offline), requested: true, now: start) == nil)
        // Back on a network after an hour in a bag: the five minutes start now.
        let back = start.addingTimeInterval(3600)
        #expect(policy.alert(display(reconnecting, at: back), requested: true, now: back) == nil)
    }

    @Test func connectedOrDisconnectedClearsEverything() {
        var policy = NotificationPolicy()
        _ = policy.alert(display(reconnecting), requested: true, now: start)
        _ = policy.alert(display(connected), requested: true, now: start)
        #expect(policy.troubleSince == nil)
        #expect(policy.alert(display(account), requested: false, now: start) == nil)
    }
}
