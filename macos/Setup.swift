// Setup readiness and account saving. Checks never sign in or read a password.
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

/// Connection prerequisites and optional features, shared by Settings and the menu.
final class SetupModel: ObservableObject {
    @Published var helper = SetupItem()
    @Published var account = SetupItem()
    @Published var codes = SetupItem()
    @Published var notifications = SetupItem()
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
    private let checks: SetupChecks
    private let storePassword: (String, String) throws -> Void

    init(controller: Controller, checks: SetupChecks = SetupChecks(),
         storePassword: @escaping (String, String) throws -> Void = { try savePassword($0, username: $1) }) {
        self.controller = controller
        self.checks = checks
        self.storePassword = storePassword
    }

    var readyToConnect: Bool { helper.state == .done && account.state == .done }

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
        if let failure = controller.settings.loadFailure { throw KVPNError.message(failure) }
        let returnToSetup = account.state != .done && !controller.settings.desired
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        try storePassword(password, name)
        try controller.updateAccount(username: name, realm: realm)
        if returnToSetup { tab = "setup" }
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
        // Coalesce requests. A late result can never count toward a newer round of checks.
        guard pending == 0 else { refreshAgain = true; return }
        activity = controller.activity.reversed()
        pending = 3
        let name = controller.settings.username
        if let failure = controller.settings.loadFailure {
            account = SetupItem(state: .needed, detail: failure)
        } else {
            account = !name.isEmpty && checks.account(name)
                ? SetupItem(state: .done, detail: "\(name), \(controller.settings.realm). The password is in your login Keychain.",
                            button: "Change…", action: { self.tab = "account" })
                : SetupItem(state: .needed, detail: name.isEmpty ? "Save your KAIST ID and password."
                    : "The saved password is missing or inaccessible. Unlock your login Keychain and choose Check Again, or save the password in Account.",
                    button: "Set Up Account…", action: { self.tab = "account" })
        }
        checks.helper { [weak self] value in
            guard let self else { return }
            if let value, isHelperStatus(value) {
                self.helper = SetupItem(state: .done, detail: "Installed and running. It starts the tunnel and sets its routes.")
            } else if value != nil {
                self.helper = SetupItem(state: .needed, detail: "The app and system helper are incompatible. Run the installer to update both together.",
                                        button: Fix.reinstall.title, action: { self.perform(.reinstall) })
            } else {
                self.helper = SetupItem(state: .needed, detail: "The system helper does not answer, so no tunnel can start.",
                                        button: Fix.repairHelper.title, action: { self.perform(.repairHelper) })
            }
            self.finishCheck()
        }
        checks.codes { [weak self] value in
            guard let self else { return }
            if value["ready"] as? Bool == true {
                self.codes = SetupItem(state: .done, detail: "SMS codes are read from Messages as they arrive.")
            } else {
                let reason = value["reason"] as? String
                let message = value["message"] as? String ?? "Messages could not be checked. Reinstall Auto KVPN if Check Again keeps failing."
                if let fix = Fix(smsReason: reason) {
                    self.codes = SetupItem(state: .needed, detail: message, button: fix.title, action: { self.perform(fix) })
                } else { self.codes = SetupItem(state: .needed, detail: message) }
            }
            self.finishCheck()
        }
        checks.notifications { [weak self] availability in
            guard let self else { return }
            self.alertAvailability = availability
            switch availability {
            case .checking:
                self.notifications = SetupItem()
            case .enabled:
                self.notifications = SetupItem(state: .done, detail: "Get a macOS alert when Auto KVPN needs your attention.")
            case .notRequested:
                self.notifications = SetupItem(state: .needed, detail: "Get a macOS alert when Auto KVPN needs your attention.",
                    button: "Enable Alerts…", action: { [weak self] in
                        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                            DispatchQueue.main.async { self?.refresh() }
                        }
                    })
            case .quiet, .off:
                let detail = availability == .quiet ? "macOS is set to show alerts quietly." : "Auto KVPN alerts are off in macOS."
                self.notifications = SetupItem(state: .needed, detail: detail, button: "Notification Settings…", action: {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                    })
            }
            self.finishCheck()
        }
    }
}

/// Read-only system boundaries. Every completion is delivered on the main thread.
struct SetupChecks {
    var account: (String) -> Bool = { hasSavedPassword(username: $0) }
    var helper: (@escaping ([String: Any]?) -> Void) -> Void = { completion in
        DispatchQueue.global().async {
            let value = try? request(helperSocket, ["operation": "status"])
            DispatchQueue.main.async { completion(value) }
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
