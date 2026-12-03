// The Settings window: display preferences, the Setup checklist, the KAIST account and recent activity.
import AppKit
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var preferences: DisplayPreferences

    var body: some View {
        TabView(selection: $model.tab) {
            GeneralView(preferences: preferences).tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            SetupView(model: model).tabItem { Label("Setup", systemImage: "checklist") }.tag("setup")
            AccountView(model: model).tabItem { Label("Account", systemImage: "person.crop.circle") }.tag("account")
            ActivityView(model: model).tabItem { Label("Activity", systemImage: "clock") }.tag("activity")
        }
        .padding(20)
        .frame(width: 520, height: 420)
    }
}

struct GeneralView: View {
    @ObservedObject var preferences: DisplayPreferences

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Statistics refresh")
                Spacer()
                Picker("Statistics refresh", selection: $preferences.refreshInterval) {
                    ForEach(DisplayRefreshInterval.allCases) { interval in Text(interval.title).tag(interval) }
                }.labelsHidden().frame(width: 180)
            }
            Text("While the status panel is open. Connection status and actions update immediately.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Network checks still run about once per minute. A faster display refresh does not send extra probes or sign-in requests.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.complete ? "Auto KVPN is ready. Choose Connect in the menu bar."
                 : "Finish these steps once. Auto KVPN then connects and renews by itself.")
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    row("System helper", model.helper)
                    row("KAIST account", model.account)
                    row("Automatic SMS codes", model.codes)
                    row("Notifications", model.notifications)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 8)
            }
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
    @State private var loaded = false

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
                Button("Save") { saveAccount() }.keyboardShortcut(.defaultAction)
                    .disabled(username.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
            }
            Text(result).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            username = model.controller.settings.username
            realm = model.controller.settings.realm
        }
    }

    private func saveAccount() {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if let failure = model.controller.settings.loadFailure { throw KVPNError.message(failure) }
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
