// When Auto KVPN interrupts the person. Recoveries it can finish alone stay silent.
import Foundation
import UserNotifications

/// Whether macOS lets Auto KVPN's alerts reach the person: not asked yet, off, listed quietly, or shown.
enum AlertAvailability: Equatable {
    case checking
    case notRequested
    case off
    case quiet
    case enabled

    init(authorization: UNAuthorizationStatus, showsBanners: Bool, listsAlerts: Bool) {
        switch authorization {
        case .notDetermined: self = .notRequested
        case .authorized, .provisional:
            if showsBanners && authorization == .authorized { self = .enabled }
            else { self = listsAlerts ? .quiet : .off }
        default: self = .off
        }
    }

    var canDeliver: Bool { self == .enabled || self == .quiet }
}

/// One notification. Its key identifies the situation, so the same one is never shown twice in a row.
struct Alert: Equatable {
    let key: String
    let title: String
    let body: String
}

/// Which alert, if any, the current display calls for. Reads only `Display`, so an alert says what the panel says.
struct NotificationPolicy {
    /// How long a requested connection may stay down without a known cause, while this Mac has a network.
    static let outageDelay: TimeInterval = 300

    /// When the current problem first appeared. Each problem says how long it may last before a notification.
    private(set) var problemSince: (key: String, time: Date)?
    /// Start of the current stretch without a tunnel while this Mac has a network. Time without any network
    /// does not count: no VPN can connect then, and the menu already says so.
    private(set) var troubleSince: Date?
    /// The last renewal announced, so each renewal is announced once.
    private(set) var announcedRenewal: UUID?
    /// Whether the announcement is still the current alert. Another alert of the same renewal replaces it for good.
    private var announcementShown = false

    mutating func alert(_ display: Display, requested: Bool, now: Date, email: Bool = false) -> Alert? {
        // A working tunnel alerts only for what its renewal will need, such as Keychain access after a reinstall,
        // so that the person can act before the renewal stops, possibly at night. The alert's key does not change
        // while the warning stays, so it is sent once.
        if requested, display.connection == .connected, let problem = display.problem, let warning = display.warning,
           problem.notifyAfter != nil {
            troubleSince = nil
            announcementShown = false
            let key = "warning:" + problem.sentence
            if problemSince?.key != key { problemSince = (key, now) }
            return Alert(key: key, title: "Auto KVPN: action required", body: warning + " " + problem.sentence)
        }
        guard requested, display.connection != .connected, display.connection != .off else {
            problemSince = nil
            troubleSince = nil
            announcementShown = false
            return nil
        }
        if display.connection == .renewing, let row = display.renewal {
            problemSince = nil
            troubleSince = nil
            if announcedRenewal != row {
                announcedRenewal = row
                announcementShown = true
            }
            return announcementShown ? Self.announcement(row) : nil
        }
        if email, let prompt = display.codePrompt, let deadline = display.codeDeadline, now < deadline.date {
            announcementShown = false
            problemSince = nil
            return Alert(key: "email:\(prompt)", title: "KAIST email code",
                         body: "Enter the six-digit code from your email by \(ReadingFormat.time(deadline.date, relativeTo: now, seconds: true)).")
        }
        if let alert = problemAlert(display, now: now) {
            announcementShown = false
            return alert
        }
        // A renewal that waits on something that is no alert yet keeps its announcement.
        if announcementShown, let row = display.renewal, row == announcedRenewal { return Self.announcement(row) }
        announcementShown = false
        return nil
    }

    /// The one announcement of a renewal: a planned interruption.
    static func announcement(_ renewal: UUID) -> Alert {
        Alert(key: "renewal:" + renewal.uuidString, title: "KVPN is renewing",
              body: "Renewing the KVPN session. About a minute offline.")
    }

    private mutating func problemAlert(_ display: Display, now: Date) -> Alert? {
        if let problem = display.problem {
            guard let delay = problem.notifyAfter else {
                problemSince = nil
                troubleSince = nil
                return nil
            }
            let key = problem.link.rawValue + ":" + display.sentence
            if problemSince?.key != key { problemSince = (key, now) }
            if troubleSince == nil { troubleSince = now }
            guard let since = problemSince?.time, now.timeIntervalSince(since) >= delay else { return nil }
            if problem.fix == .replaceSession {
                guard let deadline = display.deadline, deadline.kind == .consent, now < deadline.date else { return nil }
                return Alert(key: key, title: "Auto KVPN needs confirmation",
                             body: "Open Auto KVPN to review the active session. " + deadline.title(relativeTo: now) + ".")
            }
            if problem.fix == .restartReplacement {
                return Alert(key: key, title: "KVPN sign-in needs to restart",
                             body: "Open Auto KVPN and choose Sign In Again.")
            }
            // The title follows the mover: what the person is asked for, by the headline, or an outage Auto KVPN is
            // working on.
            let title: String
            switch display.mover {
            case .person(.action): title = "Auto KVPN: action required"
            case .person, .appOrPerson: title = "Auto KVPN: " + display.title
            case .settled, .app: title = "KVPN is not connected"
            }
            return Alert(key: key, title: title, body: display.sentence)
        }
        problemSince = nil
        let since = troubleSince ?? now
        troubleSince = since
        guard now.timeIntervalSince(since) >= Self.outageDelay else { return nil }
        return Alert(key: "outage", title: "KVPN is still not connected",
                     body: "The VPN has been down for five minutes although this Mac has a network. " + display.sentence)
    }
}

/// Delivers alerts through macOS notifications. Created only inside the installed app bundle.
final class Notifier {
    private let clearRequests: (String) -> Void
    private let schedule: (UNNotificationRequest, @escaping (Bool) -> Void) -> Void
    private var current: Alert?
    private var availability = AlertAvailability.checking
    private var deliveryID = UUID()
    static let connectionIdentifier = "auto-kvpn"
    private let testIdentifier = "auto-kvpn-test"

    convenience init(delegate: UNUserNotificationCenterDelegate) {
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        self.init(clearRequests: { identifier in
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            center.removeDeliveredNotifications(withIdentifiers: [identifier])
        }, schedule: { request, completion in
            center.add(request) { error in
                let accepted = error == nil
                DispatchQueue.main.async { completion(accepted) }
            }
        })
    }

    init(clearRequests: @escaping (String) -> Void,
         schedule: @escaping (UNNotificationRequest, @escaping (Bool) -> Void) -> Void) {
        self.clearRequests = clearRequests
        self.schedule = schedule
        clearRequests(Self.connectionIdentifier)
    }

    /// Replace or clear the alert when the required action changes. Record submission, not presentation.
    func show(_ alert: Alert?, availability: AlertAvailability, report: @escaping (String) -> Void) {
        guard current != alert || (alert != nil && self.availability != availability) else { return }
        current = alert
        self.availability = availability
        let id = UUID()
        deliveryID = id
        clearRequests(Self.connectionIdentifier)
        guard let alert, availability != .checking else { return }
        guard availability.canDeliver else {
            report("macOS alert skipped because Auto KVPN alerts are off.")
            return
        }
        submit(identifier: Self.connectionIdentifier, title: alert.title, body: alert.body,
               availability: availability) { [weak self] accepted in
            guard self?.deliveryID == id else { return }
            report(accepted ? "macOS accepted the Auto KVPN alert." : "macOS could not schedule the Auto KVPN alert.")
        }
    }

    /// Use the same presentation settings, with a separate request from connection alerts.
    func sendTest(availability: AlertAvailability, completion: @escaping (Bool) -> Void) {
        guard availability.canDeliver else { completion(false); return }
        clearRequests(testIdentifier)
        submit(identifier: testIdentifier, title: "Auto KVPN test notification",
               body: "Sent from Auto KVPN Setup.", availability: availability, completion: completion)
    }

    private func submit(identifier: String, title: String, body: String, availability: AlertAvailability,
                        completion: @escaping (Bool) -> Void) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if availability == .enabled { content.sound = .default }
        schedule(UNNotificationRequest(identifier: identifier, content: content, trigger: nil), completion)
    }
}
