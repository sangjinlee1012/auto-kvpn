// Setup readiness and account saving. Checks never sign in or display Keychain prompts.
import AppKit
import Combine
import Darwin
import UserNotifications

/// A successful installer starts the app with one empty, user-owned handoff directory.
enum InstallationNotice {
    static func consume(in directory: String = AccountSettings.directory) -> Bool {
        rmdir(directory + "/installation-complete") == 0
    }
}

enum SetupStep: Hashable {
    case helper
    case account
    case automaticSMS
    case alerts
}

struct SetupAction: Equatable, Identifiable {
    let step: SetupStep
    let title: String
    var id: SetupStep { step }
}

/// The setup facts and available actions displayed in the status panel.
struct SetupStatus {
    let ready: Bool
    let requirement: String?
    let requiredAction: SetupAction?
    let automaticSMS: String
    let alerts: String
    let optionalActions: [SetupAction]

    func action(for step: SetupStep) -> SetupAction? {
        if requiredAction?.step == step { return requiredAction }
        return optionalActions.first { $0.step == step }
    }
}

/// One row of the Setup checklist.
struct SetupItem {
    enum State { case done, needed, unknown }
    var state = State.unknown
    var detail = "Checking."
    var button: String?
    var action: (() -> Void)?
}

/// Local feedback for an explicit test. macOS reports whether it accepted the request.
enum TestNotificationState: Equatable {
    case sending
    case bannerAccepted
    case quietAccepted
    case acceptedWithChangedSettings
    case unavailable
    case failed

    var message: String {
        switch self {
        case .sending: return "Sending test…"
        case .bannerAccepted: return "macOS accepted the test. Look for a banner."
        case .quietAccepted: return "macOS accepted the test. Look in Notification Center."
        case .acceptedWithChangedSettings: return "macOS accepted the test. Alert settings changed during the test."
        case .unavailable: return "Test unavailable. Review notification settings."
        case .failed: return "macOS couldn’t schedule the test. Check System Settings → Notifications."
        }
    }
}

/// Connection prerequisites and optional features, shared by Settings and the menu.
final class SetupModel: ObservableObject {
    @Published var helper = SetupItem()
    @Published var account = SetupItem()
    @Published var codes = SetupItem()
    @Published var notifications = SetupItem()
    @Published private(set) var testNotification: TestNotificationState?
    @Published var activity: [String] = []
    @Published var tab = "setup"
    @Published var installationComplete = false
    let controller: Controller
    var perform: (Fix) -> Void = { _ in }
    var showStatus: () -> Void = {}
    var remove: () -> Void = {}
    /// Called on the main thread when a whole check has finished.
    var checked: () -> Void = {}
    private(set) var checkedAt = Date.distantPast
    private(set) var alertAvailability = AlertAvailability.checking
    private var pending = 0
    private var refreshAgain = false
    private var notificationCheck = 0
    private var appliedNotificationCheck = 0
    private let checks: SetupChecks
    private let storePassword: (String, String) throws -> Void
    private let authorizePassword: (String) throws -> String
    private let sendTestAlert: (AlertAvailability, @escaping (Bool) -> Void) -> Void

    init(controller: Controller, checks: SetupChecks = SetupChecks(),
         storePassword: @escaping (String, String) throws -> Void = { try savePassword($0, username: $1) },
         authorizePassword: @escaping (String) throws -> String = { try passwordForAccount($0, allowInteraction: true) },
         sendTestAlert: @escaping (AlertAvailability, @escaping (Bool) -> Void) -> Void = { _, completion in completion(false) }) {
        self.controller = controller
        self.checks = checks
        self.storePassword = storePassword
        self.authorizePassword = authorizePassword
        self.sendTestAlert = sendTestAlert
    }

    var readyToConnect: Bool { helper.state == .done && account.state == .done }

    /// The connection changed, so the views that read `controller.display` draw again.
    func connectionChanged() { objectWillChange.send() }

    /// The first missing prerequisite. Manual SMS entry works without either optional feature.
    private var requiredStep: SetupStep? {
        if helper.state == .needed { return .helper }
        if account.state == .needed { return .account }
        return nil
    }

    var missing: String? { requiredStep.map { item(for: $0).detail } }

    var status: SetupStatus {
        let sms: String
        switch codes.state {
        case .done: sms = "Automatic SMS on"
        case .needed: sms = "Automatic SMS unavailable"
        case .unknown: sms = "Checking automatic SMS"
        }
        let required = requiredStep.map {
            SetupAction(step: $0, title: item(for: $0).button ?? "Open Setup…")
        }
        var optional: [SetupAction] = []
        if codes.state == .needed {
            optional.append(SetupAction(step: .automaticSMS, title: codes.button ?? "Open Setup…"))
        }
        if let button = notifications.button { optional.append(SetupAction(step: .alerts, title: button)) }
        return SetupStatus(ready: readyToConnect, requirement: missing, requiredAction: required, automaticSMS: sms,
                           alerts: alertAvailability.summary, optionalActions: optional)
    }

    func run(_ step: SetupStep) -> Bool {
        guard let action = item(for: step).action else { return false }
        action()
        return true
    }

    func sendTestNotification() {
        guard alertAvailability.canDeliver, testNotification != .sending else { return }
        testNotification = .sending
        checkNotifications { [weak self] availability in
            guard let self else { return }
            guard availability.canDeliver else {
                self.testNotification = .unavailable
                return
            }
            self.sendTestAlert(availability) { [weak self] accepted in
                guard let self else { return }
                if !accepted {
                    self.testNotification = .failed
                } else if self.alertAvailability != availability {
                    self.testNotification = .acceptedWithChangedSettings
                } else {
                    self.testNotification = availability == .quiet ? .quietAccepted : .bannerAccepted
                }
            }
        }
    }

    private func item(for step: SetupStep) -> SetupItem {
        switch step {
        case .helper: return helper
        case .account: return account
        case .automaticSMS: return codes
        case .alerts: return notifications
        }
    }

    /// Saving a missing account returns to Setup so the person can choose to connect.
    func saveAccount(username: String, password: String, realm: String) throws {
        if let failure = controller.settings.loadFailure { throw KVPNError.message(failure.sentence) }
        let returnToSetup = account.state != .done && !controller.settings.desired
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        try storePassword(password, name)
        try controller.updateAccount(username: name, realm: realm, savedPassword: password)
        if returnToSetup { tab = "setup" }
        refresh()
    }

    /// Explicit macOS authorization resumes a blocked request and preserves a working tunnel.
    func allowKeychainAccess() throws {
        let password = try authorizePassword(controller.settings.username)
        controller.keychainAccessAllowed(password: password)
        refresh()
    }

    private func finishCheck() {
        guard pending > 0 else { return }
        pending -= 1
        if pending == 0 {
            if refreshAgain { refreshAgain = false; refresh(); return }
            checkedAt = Date()
            checked()
        }
    }

    func refresh() {
        // Account feedback must use a fresh secret-read check even while unrelated checks finish.
        let name = controller.settings.username
        if let failure = controller.settings.loadFailure {
            account = SetupItem(state: .needed, detail: failure.sentence)
        } else {
            account = !name.isEmpty && checks.account(name)
                ? SetupItem(state: .done, detail: "\(name), \(controller.settings.realm). Keychain access works without a prompt.",
                            button: "Change…", action: { self.tab = "account" })
                : SetupItem(state: .needed, detail: name.isEmpty ? "Save your KAIST ID and password."
                    : "Open Account and choose Allow Keychain Access. If no password is saved, enter it there.",
                    button: "Set Up Account…", action: { self.tab = "account" })
        }
        // Coalesce asynchronous requests without mixing results between rounds.
        guard pending == 0 else { refreshAgain = true; return }
        activity = controller.activity.reversed()
        pending = 3
        checks.helper { [weak self] reply in
            guard let self else { return }
            switch reply {
            case .status:
                self.helper = SetupItem(state: .done, detail: "Installed and running. It starts the tunnel and sets its routes.")
            case .incompatible, .refused:
                self.helper = SetupItem(state: .needed, detail: "The app and system helper are incompatible. Run the installer to update both together.",
                                        button: Fix.reinstall.title, action: { self.perform(.reinstall) })
            case .unanswered:
                self.helper = SetupItem(state: .needed, detail: "The system helper does not answer, so no tunnel can start.",
                                        button: Fix.repairHelper.title, action: { self.perform(.repairHelper) })
            }
            self.finishCheck()
        }
        checks.codes { [weak self] value in
            guard let self else { return }
            if value["ready"] as? Bool == true {
                self.codes = SetupItem(state: .done, detail: "Messages access OK · KVPN sender recognized.")
            } else if let reason = (value["reason"] as? String).flatMap(SMSReason.init(rawValue:)) {
                if let fix = reason.fix {
                    self.codes = SetupItem(state: .needed, detail: reason.sentence, button: fix.title, action: { self.perform(fix) })
                } else { self.codes = SetupItem(state: .needed, detail: reason.sentence) }
            } else {
                self.codes = SetupItem(state: .needed,
                                       detail: "Messages could not be checked. Reinstall Auto KVPN if Check Again keeps failing.")
            }
            self.finishCheck()
        }
        checkNotifications { [weak self] _ in self?.finishCheck() }
    }

    /// A later permission reading can arrive before a Setup refresh already in flight.
    private func checkNotifications(_ completion: @escaping (AlertAvailability) -> Void) {
        notificationCheck += 1
        let check = notificationCheck
        checks.notifications { [weak self] availability in
            guard let self else { return }
            if check > self.appliedNotificationCheck {
                self.appliedNotificationCheck = check
                self.updateNotifications(availability)
            }
            completion(self.alertAvailability)
        }
    }

    private func updateNotifications(_ availability: AlertAvailability) {
        if alertAvailability != availability, testNotification != .sending {
            testNotification = nil
        }
        alertAvailability = availability
        switch availability {
        case .checking:
            notifications = SetupItem()
        case .enabled:
            notifications = SetupItem(state: .done, detail: "Get a macOS alert when Auto KVPN needs your attention.")
        case .notRequested:
            notifications = SetupItem(state: .needed, detail: "Get a macOS alert when Auto KVPN needs your attention.",
                button: "Enable Alerts…", action: { [weak self] in
                    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                        DispatchQueue.main.async { self?.refresh() }
                    }
                })
        case .quiet, .off:
            let detail = availability == .quiet ? "macOS is set to show alerts quietly." : "Auto KVPN alerts are off in macOS."
            notifications = SetupItem(state: .needed, detail: detail, button: "Notification Settings…", action: {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
            })
        }
    }
}

/// Read-only system boundaries. Every completion is delivered on the main thread.
struct SetupChecks {
    var account: (String) -> Bool = { hasSavedPassword(username: $0) }
    var helper: (@escaping (HelperReply) -> Void) -> Void = { completion in
        DispatchQueue.global().async {
            let reply = askHelper(.status)
            DispatchQueue.main.async { completion(reply) }
        }
    }
    var codes: (@escaping ([String: Any]) -> Void) -> Void = { completion in
        guard let resources = Bundle.main.resourcePath,
              let python = try? String(contentsOfFile: resources + "/python-path", encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines) else {
            completion(["message": "The app's files are incomplete. Install Auto KVPN again."])
            return
        }
        DispatchQueue.global().async {
            let result = (try? execute(python, ["-I", resources + "/kvpn_sms.py", "--check"], timeout: 10))?.1 ?? ""
            let value = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [String: Any] ?? [:]
            DispatchQueue.main.async { completion(value) }
        }
    }
    var notifications: (@escaping (AlertAvailability) -> Void) -> Void = { completion in
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let availability = AlertAvailability(authorization: settings.authorizationStatus,
                showsBanners: settings.alertSetting == .enabled && settings.alertStyle != .none,
                listsAlerts: settings.notificationCenterSetting == .enabled)
            DispatchQueue.main.async { completion(availability) }
        }
    }
}
