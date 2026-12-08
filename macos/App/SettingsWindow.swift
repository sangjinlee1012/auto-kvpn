// The Settings window: display preferences, the readiness list in Setup, the KAIST account and recent activity.
import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var preferences: DisplayPreferences
    let activityStore: ActivityStore

    var body: some View {
        TabView(selection: $model.tab) {
            SettingsPage { GeneralView(preferences: preferences) }
                .tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            SettingsPage { SetupView(model: model, preferences: preferences) }
                .tabItem { Label("Setup", systemImage: "checklist") }.tag("setup")
            SettingsPage { AccountView(model: model) }
                .tabItem { Label("Account", systemImage: "person.crop.circle") }.tag("account")
            SettingsPage { ActivityView(model: model, store: activityStore) }
                .tabItem { Label("Activity", systemImage: "clock") }.tag("activity")
        }
        .padding(20)
        .frame(width: 520, height: 460)
    }
}

/// One owner for the inset between the native tab border and every page's content.
private struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().padding(.horizontal, 20).padding(.vertical, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct GeneralView: View {
    @ObservedObject var preferences: DisplayPreferences

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PresencePicker(preferences: preferences)
            Divider()
            HStack {
                Text("Appearance")
                Spacer()
                Picker("Appearance", selection: $preferences.appearance) {
                    ForEach(AppearanceChoice.allCases) { choice in Text(choice.rawValue).tag(choice) }
                }.labelsHidden().frame(width: 180)
            }
            Text("For the windows, the status panel and alerts. System follows macOS. The menu bar shield follows the menu bar.")
                .textRole(.sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Text("Status Icon")
                Spacer()
                Picker("Status Icon", selection: $preferences.iconStyle) {
                    ForEach(StatusIconStyle.allCases) { style in Text(style.rawValue).tag(style) }
                }.labelsHidden().frame(width: 180)
            }
            Text("Color uses green when connected and amber when action is required, in the menu bar and on the Dock icon. Monochrome follows the macOS menu bar appearance.")
                .textRole(.sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                Text("Statistics refresh")
                Spacer()
                Picker("Statistics refresh", selection: $preferences.refreshInterval) {
                    ForEach(DisplayRefreshInterval.allCases) { interval in Text(interval.title).tag(interval) }
                }.labelsHidden().frame(width: 180)
            }
            Text("While the status panel or window is open. Connection status and actions update immediately.")
                .textRole(.sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("Network checks still run about once per minute. A faster display refresh does not send extra probes or sign-in requests.")
                .textRole(.sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Show Auto KVPN in (STA-10), in General with its explanation and on the Setup page as one row. It applies at once.
struct PresencePicker: View {
    @ObservedObject var preferences: DisplayPreferences
    var explained = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Show Auto KVPN in")
                Spacer()
                Picker("Show Auto KVPN in", selection: $preferences.presence) {
                    ForEach(AppPresence.allCases) { presence in Text(presence.title).tag(presence) }
                }.labelsHidden().frame(width: 180)
            }
            if explained {
                Text("Menu Bar shows a shield that opens the status panel. Dock and Window shows a Dock icon and a status window instead. Both shows all of them.")
                    .textRole(.sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The one readiness list (RDY-1): every item with its state and its fix, then where the app is shown and Connect.
/// The list's rows, the picker and the footer share one trailing edge.
struct SetupView: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var preferences: DisplayPreferences

    var body: some View {
        let readiness = model.readiness
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if model.installationComplete {
                        Label("Installation complete", systemImage: "checkmark.circle")
                            .textRole(.note).foregroundStyle(.secondary)
                    }
                    Text(readiness.summary).textRole(.sectionHeading).accessibilityAddTraits(.isHeader)
                    ForEach(Readiness.Item.allCases, id: \.self) { item in
                        row(item, readiness)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            PresencePicker(preferences: preferences, explained: false).textRole(.sentence)
            HStack {
                Button("Check Again") {
                    model.controller.refresh()
                    model.refresh()
                }.action()
                Button("Remove Auto KVPN…") { model.remove() }.action()
                Spacer()
                if !model.controller.display.actions.contains(.connect) {
                    Button("View Status", action: model.showStatus).action(.prominent)
                } else if readiness.readyToConnect {
                    Button("Connect") {
                        model.controller.connect()
                        model.showStatus()
                    }.action(.prominent)
                }
            }
        }
    }

    private func row(_ item: Readiness.Item, _ readiness: Readiness) -> some View {
        let state = readiness.state(item)
        return HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: state.symbol).foregroundStyle(state.tint)
                .accessibilityLabel(state.title)
            VStack(alignment: .leading, spacing: 4) {
                // An item's fix and its own control are inline actions of the row, as in the status view's
                // readiness line (STA-15), and at the row's trailing edge.
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title).textRole(.itemTitle)
                    Spacer(minLength: 8)
                    if let fix = readiness.fix(item) { Button(fix.title) { model.perform(fix) }.inlineAction() }
                    actions(item)
                }
                Text(readiness.detail(item))
                    .textRole(.note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if item == .notifications, let feedback = model.testNotification?.message {
                    Text(feedback).textRole(.note).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.textRole(.sentence)
    }

    @ViewBuilder private func actions(_ item: Readiness.Item) -> some View {
        switch item {
        case .automaticSMS:
            Toggle("Automatic SMS", isOn: Binding(get: { model.controller.settings.automaticSMS },
                                                  set: { try? model.setAutomaticSMS($0) }))
                .labelsHidden().toggleStyle(.switch).inlineControl()
        case .notifications where model.alertAvailability.canDeliver:
            Button("Send Test Notification", action: model.sendTestNotification).inlineAction()
                .disabled(model.testNotification == .sending)
        default:
            EmptyView()
        }
    }
}

extension Readiness.State {
    /// Each state has its own symbol, so the list keeps its meaning without color.
    var symbol: String {
        switch self {
        case .checking: return "circle.dotted"
        case .ready: return "checkmark.circle.fill"
        case .unknown: return "questionmark.circle"
        case .problem: return "exclamationmark.circle.fill"
        case .offByChoice: return "minus.circle"
        }
    }

    var title: String {
        switch self {
        case .checking: return "Checking"
        case .ready: return "Ready"
        case .unknown: return "Not known"
        case .problem: return "Problem"
        case .offByChoice: return "Off by choice"
        }
    }

    var tint: Color {
        switch self {
        case .ready: return Palette.connected
        case .problem: return Palette.attention
        case .checking, .unknown, .offByChoice: return Palette.neutral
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
            if !model.controller.settings.username.isEmpty && !model.readiness.isReady(.password) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Use the saved password").textRole(.sectionHeading)
                    Text("If macOS asks, choose Always Allow. Your Mac password stays with macOS.")
                        .textRole(.sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("Allow Keychain Access…") {
                        do {
                            try model.allowKeychainAccess()
                            result = model.readiness.isReady(.password) ? "Keychain access is ready."
                                : "Available for this run. Choose Always Allow to keep access after reopening the app."
                        } catch { result = error.localizedDescription }
                    }.action()
                }
                Divider()
            } else {
                Text(model.readiness.isReady(.password)
                     ? "Your account is saved. You do not need to re-enter the password to connect."
                     : "Enter your KAIST ID and password. After saving, choose Connect in Setup.")
                    .textRole(.sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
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
            Text(model.readiness.isReady(.password)
                 ? "Saving a password for this account keeps a working tunnel connected. Changing the KAIST ID or realm starts a new connection."
                 : "Use your KAIST password here. Auto KVPN stores it in your login Keychain.")
                .textRole(.note).foregroundStyle(.secondary)
            if changesAccountDuringSMS {
                Text(Display.accountChangeRefused).textRole(.note).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Save") { saveAccount() }.keyboardShortcut(.defaultAction).action()
                    .disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty
                              || changesAccountDuringSMS)
            }
            Text(result).textRole(.note).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            username = model.controller.settings.username
            realm = model.controller.settings.realm
        }
    }

    /// Another account while a sign-in waits for its SMS code would start a second request (SGN-4, D4).
    private var changesAccountDuringSMS: Bool {
        let typed = Account(username: username.trimmingCharacters(in: .whitespacesAndNewlines), realm: realm)
        return typed != Account(username: model.controller.settings.username, realm: model.controller.settings.realm)
            && !model.controller.display.actions.contains(.changeAccount)
    }

    private func saveAccount() {
        do {
            try model.saveAccount(username: username, password: password, realm: realm)
            password = ""
            result = "Saved."
        } catch { result = error.localizedDescription }
    }
}
