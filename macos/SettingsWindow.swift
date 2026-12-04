// The Settings window: display preferences, the Setup checklist, the KAIST account and recent activity.
import AppKit
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var preferences: DisplayPreferences
    let activityStore: ActivityStore

    var body: some View {
        TabView(selection: $model.tab) {
            SettingsPage { GeneralView(preferences: preferences) }
                .tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            SettingsPage { SetupView(model: model) }
                .tabItem { Label("Setup", systemImage: "checklist") }.tag("setup")
            SettingsPage { AccountView(model: model) }
                .tabItem { Label("Account", systemImage: "person.crop.circle") }.tag("account")
            SettingsPage { ActivityView(model: model, store: activityStore) }
                .tabItem { Label("Activity", systemImage: "clock") }.tag("activity")
        }
        .padding(20)
        .frame(width: 520, height: 420)
    }
}

/// One owner for the inset between the native tab border and every page's content.
private struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct GeneralView: View {
    @ObservedObject var preferences: DisplayPreferences

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Menu Bar Icon")
                Spacer()
                Picker("Menu Bar Icon", selection: $preferences.iconStyle) {
                    ForEach(MenuBarIconStyle.allCases) { style in Text(style.rawValue).tag(style) }
                }.labelsHidden().frame(width: 180)
            }
            Text("Color uses green when connected and amber when action is required. Monochrome follows the macOS menu bar appearance.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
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
            VStack(alignment: .leading, spacing: 4) {
                Text("Connect to KAIST").font(.headline)
                if model.installationComplete {
                    Text("Installation complete").font(.caption).foregroundStyle(.secondary)
                }
                Text(setupInstruction).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    row("System helper", model.helper)
                    row("KAIST account", model.account)
                    Divider()
                    Text("Optional Setup").font(.headline).accessibilityAddTraits(.isHeader)
                    row("Automatic SMS codes", model.codes)
                    row("Notifications", model.notifications)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 8)
            }
            HStack {
                Button("Check Again") { model.refresh() }
                Button("Remove Auto KVPN…") { model.remove() }
                Spacer()
                if model.controller.settings.desired {
                    Button("View Status", action: model.showStatus)
                } else if model.readyToConnect {
                    Button("Connect") {
                        model.controller.connect()
                        model.showStatus()
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var setupInstruction: String {
        if model.controller.settings.desired { return "Open the status panel for the connection progress and any action it needs." }
        if model.readyToConnect { return "Choose Connect to start. You can enter the SMS code by hand when asked." }
        if model.helper.state == .needed { return "Follow the system helper instructions below to prepare this Mac." }
        if model.account.state == .needed { return "Save your KAIST account first. Then choose Connect here." }
        return "Checking this Mac for the requirements to connect."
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
        VStack(alignment: .leading, spacing: 16) {
            Text(model.account.state == .done
                 ? "Your account is saved. You do not need to re-enter the password to connect."
                 : "Enter your KAIST ID and password. After saving, choose Connect in Setup.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    Text("KAIST ID")
                    TextField("KAIST ID", text: $username).labelsHidden()
                }
                GridRow {
                    Text("KAIST password")
                    SecureField("Enter to save changes", text: $password)
                        .accessibilityLabel("KAIST password")
                }
                GridRow {
                    Text("Realm")
                    Picker("Realm", selection: $realm) {
                        ForEach(["KAIST Members", "Visitors", "Graduates"], id: \.self) { Text($0) }
                    }.labelsHidden()
                }
            }
            Text(model.account.state == .done
                 ? "Enter your KAIST password to save changes. Saving restarts a requested connection."
                 : "Use your KAIST password here. Auto KVPN stores it in your login Keychain.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Save") { saveAccount() }.keyboardShortcut(.defaultAction)
                    .disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty)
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
        do {
            try model.saveAccount(username: username, password: password, realm: realm)
            password = ""
            result = "Saved."
        } catch { result = error.localizedDescription }
    }
}
