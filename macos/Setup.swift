// Read-only setup checks, shared by the menu and Settings. Checks never sign in or read a password.
import AppKit
import Combine
import UserNotifications

/// One row of the Setup checklist.
struct SetupItem {
    enum State { case done, needed, unknown }
    var state = State.unknown
    var detail = "Checking."
    var button: String?
    var action: (() -> Void)?
}

/// The four things a working Auto KVPN needs, each checked without changing anything.
final class SetupModel: ObservableObject {
    @Published var helper = SetupItem()
    @Published var account = SetupItem()
    @Published var codes = SetupItem()
    @Published var notifications = SetupItem()
    @Published var activity: [String] = []
    @Published var tab = "setup"
    let controller: Controller
    var perform: (Fix) -> Void = { _ in }
    var remove: () -> Void = {}
    /// Called on the main thread when a whole check has finished.
    var checked: () -> Void = {}
    private(set) var checkedAt = Date.distantPast
    private var pending = 0
    private var refreshAgain = false
    private let checks: SetupChecks

    init(controller: Controller, checks: SetupChecks = SetupChecks()) {
        self.controller = controller
        self.checks = checks
    }

    var complete: Bool { [helper, account, codes].allSatisfy { $0.state == .done } }

    /// The first step that Auto KVPN cannot work as intended without, in words for the menu. Notifications
    /// are left out: declining them is the person's choice, and the menu still shows every problem.
    var missing: String? {
        if helper.state == .needed { return "The system helper needs attention." }
        if account.state == .needed {
            return controller.settings.loadFailure == nil ? "KAIST account setup is incomplete." : "Saved settings need recovery."
        }
        if codes.state == .needed { return "SMS codes cannot be read automatically yet." }
        return nil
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
                    button: "Set Up…", action: { self.tab = "account" })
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
                let message = value["message"] as? String ?? "Messages could not be checked. Reinstall Auto KVPN if Check Again keeps failing."
                if let fix = Fix(smsReason: value["reason"] as? String) {
                    self.codes = SetupItem(state: .needed, detail: message, button: fix.title, action: { self.perform(fix) })
                } else { self.codes = SetupItem(state: .needed, detail: message) }
            }
            self.finishCheck()
        }
        checks.notifications { [weak self] status in
            guard let self else { return }
            switch status {
            case .authorized, .provisional:
                self.notifications = SetupItem(state: .done, detail: "Auto KVPN tells you when it needs you.")
            case .notDetermined:
                self.notifications = SetupItem(state: .needed, detail: "Optional. Allow notifications so Auto KVPN can tell you when it needs you.",
                    button: "Allow…", action: {
                        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                            DispatchQueue.main.async { self.refresh() }
                        }
                    })
            default:
                self.notifications = SetupItem(state: .needed, detail: "Optional. Notifications are off, so you only see problems in the menu.",
                    button: "Open Notification Settings…", action: {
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
    var notifications: (@escaping (UNAuthorizationStatus) -> Void) -> Void = { completion in
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async { completion(settings.authorizationStatus) }
        }
    }
}
