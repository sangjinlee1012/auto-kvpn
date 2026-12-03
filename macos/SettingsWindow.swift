// The Settings window: the Setup checklist, the KAIST account and recent activity.
import AppKit
import SwiftUI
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

    init(controller: Controller) { self.controller = controller }

    var complete: Bool { [helper, account, codes, notifications].allSatisfy { $0.state == .done } }

    func refresh() {
        activity = controller.activity.reversed()
        DispatchQueue.global().async { [weak self] in
            let answered = (try? request(helperSocket, ["operation": "status"]))?["error"] == nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.helper = answered
                    ? SetupItem(state: .done, detail: "Installed and running. It starts the tunnel and sets its routes.")
                    : SetupItem(state: .needed, detail: "The system helper does not answer, so no tunnel can start.",
                                button: Fix.repairHelper.title, action: { self.perform(.repairHelper) })
            }
        }
        let name = controller.settings.username
        account = !name.isEmpty && hasSavedPassword(username: name)
            ? SetupItem(state: .done, detail: "\(name), \(controller.settings.realm). The password is in your login Keychain.",
                        button: "Change…", action: { self.tab = "account" })
            : SetupItem(state: .needed, detail: "Save your KAIST ID and password.", button: "Set Up…", action: { self.tab = "account" })
        checkCodes()
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch settings.authorizationStatus {
                case .authorized, .provisional:
                    self.notifications = SetupItem(state: .done, detail: "Auto KVPN tells you when it needs you.")
                case .notDetermined:
                    self.notifications = SetupItem(state: .needed, detail: "Allow notifications so Auto KVPN can tell you when it needs you.",
                        button: "Allow…", action: {
                            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                                DispatchQueue.main.async { self.refresh() }
                            }
                        })
                default:
                    self.notifications = SetupItem(state: .needed, detail: "Notifications are off, so you only see problems in the menu.",
                        button: "Open Notification Settings…", action: {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        })
                }
            }
        }
    }

    /// Asks the same reader the sign-in uses whether a code could be read now.
    private func checkCodes() {
        guard let resources = Bundle.main.resourcePath,
              let python = try? String(contentsOfFile: resources + "/python-path", encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        DispatchQueue.global().async { [weak self] in
            let result = (try? execute(python, ["-I", resources + "/kvpn_sms.py", "--check"], timeout: 10))?.1 ?? ""
            let value = (try? JSONSerialization.jsonObject(with: Data(result.utf8))) as? [String: Any] ?? [:]
            DispatchQueue.main.async {
                guard let self else { return }
                if value["ready"] as? Bool == true {
                    self.codes = SetupItem(state: .done, detail: "SMS codes are read from Messages as they arrive.")
                    return
                }
                let message = value["message"] as? String ?? "Messages could not be checked."
                switch Fix(smsReason: value["reason"] as? String) {
                case .fullDiskAccess?:
                    self.codes = SetupItem(state: .needed, detail: message, button: Fix.fullDiskAccess.title,
                                           action: { self.perform(.fullDiskAccess) })
                case .messages?:
                    self.codes = SetupItem(state: .needed, detail: message, button: Fix.messages.title,
                                           action: { self.perform(.messages) })
                default:
                    // No KVPN text yet: the first code is typed once, later ones are read automatically.
                    self.codes = SetupItem(state: .unknown, detail: message)
                }
            }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        TabView(selection: $model.tab) {
            SetupView(model: model).tabItem { Label("Setup", systemImage: "checklist") }.tag("setup")
            AccountView(model: model).tabItem { Label("Account", systemImage: "person.crop.circle") }.tag("account")
            ActivityView(model: model).tabItem { Label("Activity", systemImage: "clock") }.tag("activity")
        }
        .padding(20)
        .frame(width: 520, height: 420)
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.complete ? "Auto KVPN is ready. Choose Connect in the menu bar."
                 : "Finish these steps once. Auto KVPN then connects and renews by itself.")
                .font(.callout).foregroundStyle(.secondary)
            row("System helper", model.helper)
            row("KAIST account", model.account)
            row("Automatic SMS codes", model.codes)
            row("Notifications", model.notifications)
            Spacer()
            HStack {
                Button("Check Again") { model.refresh() }
                Spacer()
                Button("Remove Auto KVPN…") { model.remove() }
            }
        }
    }

    private func row(_ title: String, _ item: SetupItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: item.state == .done ? "checkmark.circle.fill" : item.state == .needed ? "exclamationmark.circle.fill" : "circle.dotted")
                .foregroundStyle(item.state == .done ? Color.green : item.state == .needed ? Color.orange : Color.secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(item.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let button = item.button, let action = item.action { Button(button, action: action).padding(.top, 2) }
            }
            Spacer(minLength: 0)
        }
    }
}

struct AccountView: View {
    @ObservedObject var model: SetupModel
    @State private var username = ""
    @State private var password = ""
    @State private var realm = "KAIST Members"
    @State private var result = ""

    var body: some View {
        Form {
            Text("Auto KVPN signs in to KVPN with this KAIST account.").font(.callout).foregroundStyle(.secondary)
            TextField("KAIST ID", text: $username)
            SecureField("KAIST password", text: $password)
            Picker("Realm", selection: $realm) { ForEach(["KAIST Members", "Visitors", "Graduates"], id: \.self) { Text($0) } }
            Text("The password goes into your login Keychain. This is never your Mac password. Saving reconnects a running connection.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Text(result).font(.caption).foregroundStyle(.secondary)
                Button("Save") { saveAccount() }.keyboardShortcut(.defaultAction)
                    .disabled(username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            username = model.controller.settings.username
            realm = model.controller.settings.realm
        }
    }

    private func saveAccount() {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try savePassword(password, username: name)
            try model.controller.updateAccount(username: name, realm: realm)
            password = ""
            result = "Saved."
            model.refresh()
        } catch { result = error.localizedDescription }
    }
}

struct ActivityView: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("State changes since Auto KVPN started, newest first. Passwords, cookies and codes never appear here.")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                Text(model.activity.isEmpty ? "Nothing yet." : model.activity.joined(separator: "\n"))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
}
