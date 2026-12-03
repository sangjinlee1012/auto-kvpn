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
    /// How long a requested connection may stay down, while the Mac is online, before the person is told.
    static let outageDelay: TimeInterval = 300

    /// Start of the current stretch without a tunnel while online. Offline time does not count,
    /// because no VPN can connect then and the menu already says so.
    private(set) var troubleSince: Date?

    mutating func alert(state: String, detail: String, automaticCode: Bool, desired: Bool,
                        online: Bool, now: Date) -> Alert? {
        guard desired, state != "connected", state != "off" else { troubleSince = nil; return nil }
        if state == "attention" { return Alert(key: "attention:" + detail, title: "Auto KVPN needs you", body: detail) }
        if state == "code" && !automaticCode {
            return Alert(key: "code:" + detail, title: "Enter the KVPN SMS code", body: detail)
        }
        guard online else { troubleSince = nil; return nil }
        let since = troubleSince ?? now
        troubleSince = since
        guard now.timeIntervalSince(since) >= Self.outageDelay else { return nil }
        return Alert(key: "outage", title: "Auto KVPN is still reconnecting",
                     body: "The VPN has been down for 5 minutes although this Mac is online. " + detail)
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
