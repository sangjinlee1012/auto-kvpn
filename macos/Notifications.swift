// When Auto KVPN interrupts the person. Recoveries it can finish alone stay silent.
import Foundation
import UserNotifications

/// One notification. Its key identifies the situation, so the same one is never shown twice in a row.
struct Alert: Equatable {
    let key: String
    let title: String
    let body: String
}

struct NotificationPolicy {
    /// How long a requested connection may stay down without a known cause, while this Mac has a network.
    static let outageDelay: TimeInterval = 300

    /// When the current finding first appeared. Each finding says how long it may last before a notification.
    private(set) var findingSince: (key: String, time: Date)?
    /// Start of the current stretch without a tunnel while this Mac has a network. Time without any network
    /// does not count: no VPN can connect then, and the menu already says so.
    private(set) var troubleSince: Date?

    mutating func alert(connection: Connection, message: String, finding: Finding?, requested: Bool, now: Date) -> Alert? {
        guard requested, connection != .connected, connection != .off else {
            findingSince = nil
            troubleSince = nil
            return nil
        }
        if let finding {
            guard let delay = finding.notifyAfter else {
                findingSince = nil
                troubleSince = nil
                return nil
            }
            let key = finding.link.rawValue + ":" + finding.sentence
            if findingSince?.key != key { findingSince = (key, now) }
            if troubleSince == nil { troubleSince = now }
            guard let since = findingSince?.time, now.timeIntervalSince(since) >= delay else { return nil }
            let title = connection == .needsYou ? "Auto KVPN needs you" : "KVPN is not connected"
            return Alert(key: key, title: title, body: finding.sentence)
        }
        findingSince = nil
        let since = troubleSince ?? now
        troubleSince = since
        guard now.timeIntervalSince(since) >= Self.outageDelay else { return nil }
        return Alert(key: "outage", title: "KVPN is still not connected",
                     body: "The VPN has been down for five minutes although this Mac has a network. " + message)
    }
}

/// Delivers alerts through macOS notifications. Created only inside the installed app bundle.
final class Notifier {
    private let center = UNUserNotificationCenter.current()
    private var shown: String?

    init(delegate: UNUserNotificationCenterDelegate) {
        center.delegate = delegate
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Show a new alert once. When the connection is healthy or off, clear what was shown.
    func show(_ alert: Alert?, resolved: Bool) {
        guard let alert else {
            if resolved && shown != nil {
                shown = nil
                center.removeAllDeliveredNotifications()
            }
            return
        }
        guard alert.key != shown else { return }
        shown = alert.key
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.sound = .default
        center.removeAllDeliveredNotifications()
        center.add(UNNotificationRequest(identifier: "auto-kvpn", content: content, trigger: nil))
    }
}
