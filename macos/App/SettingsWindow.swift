// The Settings window: display preferences, the readiness list in Setup, the KAIST account and recent activity.
import AppKit
import SwiftUI

/// The Settings window's size. Every tab has one width, and the window takes the chosen tab's height, as
/// macOS settings windows do, so General, Setup and Account show all their content without scrolling. Activity
/// lists a record of unbounded length, so it has a stated height and its list scrolls.
enum SettingsLayout {
    /// The window's content width, in points, for every tab.
    static let width: CGFloat = 520
    /// Activity's content height, in points: the filters, about eight entries and the footer.
    static let activityHeight: CGFloat = 520
    /// The inset between the native tab border and a page's content on the leading and trailing sides, in points.
    static let pageMargin: CGFloat = 20
    /// The same inset at the top and the bottom, in points.
    static let pageVerticalMargin: CGFloat = 12
    /// The window's style: a titled window that closes and does not resize, because its tabs size it.
    static let style: NSWindow.StyleMask = [.titled, .closable]

    /// The Settings window, created once by the app. Its content view controller hosts `SettingsView` with the
    /// hosting controller's standard sizing, which makes the window's content exactly the view's size, so the
    /// window resizes when the chosen tab changes. A tab taller than `visibleHeight`, the screen's visible height in
    /// points, scrolls.
    static func makeWindow(model: SetupModel, preferences: DisplayPreferences, activityStore: ActivityStore,
                           visibleHeight: CGFloat = ScreenRoom.visibleHeight) -> NSWindow {
        let view = SettingsView(model: model, preferences: preferences, activityStore: activityStore,
                                maxHeight: maxContentHeight(visibleHeight: visibleHeight))
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Auto KVPN Settings"
        window.styleMask = style
        window.isReleasedWhenClosed = false
        // The window takes its first tab's size at its next constraint update, so it is sized now, before it is
        // centred.
        window.updateConstraintsIfNeeded()
        window.center()
        return window
    }

    /// The window's tallest content on a screen whose visible height is `visibleHeight`, in points: that height less
    /// the title bar.
    static func maxContentHeight(visibleHeight: CGFloat) -> CGFloat {
        NSWindow.contentRect(forFrameRect: NSRect(x: 0, y: 0, width: width, height: visibleHeight), styleMask: style).height
    }
}

/// The Settings window's content: its four tabs, each at its own height.
struct SettingsView: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var preferences: DisplayPreferences
    let activityStore: ActivityStore
    /// The window's tallest content, in points: the screen's visible height less the title bar.
    var maxHeight = CGFloat.infinity

    var body: some View {
        TabView(selection: $model.tab) {
            SettingsPage { GeneralView(preferences: preferences) }
                .tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            SettingsPage { SetupView(model: model) }
                .tabItem { Label("Setup", systemImage: "checklist") }.tag("setup")
            SettingsPage { AccountView(model: model) }
                .tabItem { Label("Account", systemImage: "person.crop.circle") }.tag("account")
            ActivityView(model: model, store: activityStore)
                .padding(.horizontal, SettingsLayout.pageMargin).padding(.vertical, SettingsLayout.pageVerticalMargin)
                .frame(idealHeight: SettingsLayout.activityHeight)
                .tabItem { Label("Activity", systemImage: "clock") }.tag("activity")
        }
        .padding(20)
        .frame(width: SettingsLayout.width)
        // The chosen tab's natural height, up to what the screen leaves. The hosting controller gives the window
        // this size.
        .frame(maxHeight: maxHeight)
        .fixedSize()
    }
}

/// A page of General, Setup or Account inside the native tab border, with the page margins. It scrolls only when it
/// is taller than the screen leaves room for, and then its scroller sits in the page's margin.
private struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollArea(margin: SettingsLayout.pageMargin) { content().padding(.vertical, SettingsLayout.pageVerticalMargin) }
    }
}

/// The General tab: where the app shows itself, its appearance, the icon style and the refresh interval.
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
            Text("In the menu bar, a green lock means connected, a red X means off and an orange exclamation mark signals a problem. Monochrome follows macOS.")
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
        }
    }
}

/// Show Auto KVPN in, with its explanation. It applies at once.
struct PresencePicker: View {
    @ObservedObject var preferences: DisplayPreferences

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Show Auto KVPN in")
                Spacer()
                Picker("Show Auto KVPN in", selection: $preferences.presence) {
                    ForEach(AppPresence.allCases) { presence in Text(presence.title).tag(presence) }
                }.labelsHidden().frame(width: 180)
            }
            Text("Menu Bar shows a shield that opens the status panel. Dock and Window shows a Dock icon and a status window instead. Both shows all of them.")
                .textRole(.sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The one readiness list: every item with its state and its fix, then Connect. An item's parts sit
/// indented under it and show only while it is on, as Messages access and SMS code delivery under Automatic SMS.
/// The list's rows and the footer share one trailing edge.
struct SetupView: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        let readiness = model.readiness
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 12) {
                Text(readiness.summary).textRole(.sectionHeading).accessibilityAddTraits(.isHeader)
                VerificationCodePicker(email: model.controller.settings.emailDelivery,
                                       canChange: model.controller.canChangeDelivery) {
                    model.setEmailDelivery($0)
                }
                let email = model.controller.settings.emailDelivery
                if email {
                    Text("At sign-in or renewal, paste the six digits from your email and press Return.")
                        .textRole(.sentence).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Readiness.Item.listed.filter { !email || $0 != .automaticSMS }, id: \.self) { item in
                    row(item, readiness)
                    if readiness.state(item) != .offByChoice {
                        ForEach(item.parts, id: \.self) { part in
                            row(part, readiness).padding(.leading, SetupView.partIndent)
                        }
                    }
                }
            }
            Divider()
            HStack {
                Button("Check Again") {
                    model.controller.refresh()
                    model.refresh()
                }.action()
                Button("Remove Auto KVPN…") { model.remove() }.action()
                Spacer()
                // Connect by the status's own rule, so Setup and the status offer it in the same states.
                if !model.controller.display.actions.contains(.connect) {
                    Button("View Status", action: model.showStatus).action(.prominent)
                } else if model.controller.display.offersConnect(ready: readiness.readyToConnect) {
                    Button("Connect") {
                        model.controller.connect()
                        model.showStatus()
                    }.action(.prominent)
                }
            }
        }
    }

    /// A part's indent under its item, in points: the state symbol's width and the row's spacing, so a part's
    /// symbol starts under its item's name.
    static let partIndent: CGFloat = 26

    private func row(_ item: Readiness.Item, _ readiness: Readiness) -> some View {
        let state = readiness.state(item)
        return HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: state.symbol).foregroundStyle(state.tint)
                .accessibilityLabel(state.title)
            VStack(alignment: .leading, spacing: 4) {
                // An item's fix and its own control are inline actions of the row, as in the
                // status view's Setup group, and at the row's trailing edge.
                // A fix that appears when a check answers does not make the row taller.
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title).textRole(.itemTitle)
                    Spacer(minLength: 8)
                    if let fix = readiness.fix(item) { Button(fix.title) { model.perform(fix) }.inlineAction() }
                    actions(item)
                }.reservesInlineActionHeight()
                // An item's feedback, the test's result or why Automatic SMS was not saved, stands in its own
                // sentence for its lifetime, so no row moves and no room waits empty under it.
                FeedbackSentence(feedback: feedback(item), resting: readiness.detail(item), role: .note)
                    .foregroundStyle(.secondary)
            }
        }.textRole(.sentence)
    }

    /// The feedback of the action an item offers, only for an outcome its state cannot show. Allow Keychain Access
    /// reports through the KAIST password item's own state, and Account says every outcome at the end of its page.
    private func feedback(_ item: Readiness.Item) -> Feedback? {
        switch item {
        case .notifications: return model.feedback[.testNotification]
        case .automaticSMS: return model.feedback[.automaticSMS]
        default: return nil
        }
    }

    @ViewBuilder private func actions(_ item: Readiness.Item) -> some View {
        switch item {
        case .automaticSMS:
            // A setting that could not be saved shows why as the item's feedback, and the switch keeps the saved value.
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

/// What the Account tab shows, one value, so that the change form of a saved account cannot show without one.
enum AccountPage: Equatable {
    /// No account is saved: the form is the page, with Save.
    case new
    /// The account is saved and its password is readable: nothing to do here. `changing`: the person chose
    /// Change Account or Password…, so the form shows with Cancel and Save.
    case saved(changing: Bool)
    /// The account is saved and macOS asks before its password is read: Allow Keychain Access… is the one step,
    /// and Change Account or Password… follows. `changing` as for `saved`.
    case locked(changing: Bool)

    /// The page for `readiness`, where `changing` is the saved account the person chose to change, if any. A
    /// choice made for another account, or for one no longer saved, is not a change of this one.
    init(readiness: Readiness, saved: Account, changing: Account?) {
        let changes = changing == saved
        if readiness.savedPasswordNeedsAccess { self = .locked(changing: changes) }
        else if readiness.isReady(.password) { self = .saved(changing: changes) }
        else { self = .new }
    }

    /// Whether the form with its fields and Save shows.
    var showsForm: Bool { self != .saved(changing: false) && self != .locked(changing: false) }

    /// Whether the form is a change of a saved account, which Cancel ends.
    var changing: Bool { self == .saved(changing: true) || self == .locked(changing: true) }
}

/// The Account tab. A saved account shows as what is saved, with one button to change it, so the page never looks
/// like a form that waits to be filled in. The form shows only when there is no account yet or after the person
/// chooses to change it.
struct AccountView: View {
    @ObservedObject var model: SetupModel
    /// The fields start with the saved account, once for the view's life, so a form typed into keeps its text
    /// when the person looks at another tab.
    @State private var username: String
    @State private var password = ""
    @State private var realm: String
    /// The saved account the person chose Change Account or Password… for, until they save or cancel
    /// (`AccountPage`).
    @State private var changing: Account?

    /// `editing` opens the form of the saved account at once, for a picture or a test.
    init(model: SetupModel, editing: Bool = false) {
        self.model = model
        let settings = model.controller.settings
        _username = State(initialValue: settings.username)
        _realm = State(initialValue: settings.realm)
        _changing = State(initialValue: editing ? Account(username: settings.username, realm: settings.realm) : nil)
    }

    private var savedAccount: Account {
        Account(username: model.controller.settings.username, realm: model.controller.settings.realm)
    }

    var body: some View {
        let page = AccountPage(readiness: model.readiness, saved: savedAccount, changing: changing)
        VStack(alignment: .leading, spacing: 16) {
            switch page {
            case .new:
                Text("Enter your KAIST ID and password. After saving, choose Connect in Setup.")
                    .textRole(.sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                form
                Text("Use your KAIST password here. Auto KVPN stores it in your login Keychain.")
                    .textRole(.note).foregroundStyle(.secondary)
            case .saved(let changing):
                if changing { change } else { saved }
            case .locked(let changing):
                // A saved password that needs permission has one step, which comes first. Changing the account is a
                // different task with its own name, not a second way to the same result.
                VStack(alignment: .leading, spacing: 8) {
                    Text("Allow access to your KAIST password").textRole(.sectionHeading)
                    // The password item's own sentence, so Account and Setup say the same.
                    Text(model.readiness.detail(.password) + " Nothing needs to be typed here. Your Mac password stays with macOS.")
                        .textRole(.sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    // Its result shows as Account's feedback.
                    Button("Allow Keychain Access…") { model.allowKeychainAccess() }.action(.prominent)
                }
                Divider()
                if changing { change } else { changeButton }
            }
            if page.showsForm {
                if changesAccountDuringSMS, let refusal = model.controller.display.accountChangeRefusal {
                    Text(refusal).textRole(.note).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    if page.changing { Button("Cancel") { stopEditing() }.keyboardShortcut(.cancelAction).action() }
                    Button("Save") { saveAccount() }.keyboardShortcut(.defaultAction).action()
                        .disabled(username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty
                                  || changesAccountDuringSMS)
                }
            }
            // Where a step is still open, its result, which may be a long Keychain error, has its room at the page's
            // end before it appears. The saved account shows it in its own sentence.
            if page != .saved(changing: false) {
                PageEndFeedback(feedback: model.feedback[.account], capacity: AccountView.resultLines, role: .note)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The saved account as plain text, with the one button that opens the form.
    @ViewBuilder private var saved: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your KAIST account is saved").textRole(.sectionHeading)
            // The result of Save or Allow Keychain Access stands in this sentence for its lifetime, so no room waits
            // empty at the page's end.
            FeedbackSentence(feedback: model.feedback[.account], resting: "Auto KVPN signs in with it. Nothing needs to be typed here.",
                             role: .sentence)
                .foregroundStyle(.secondary)
        }
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
            GridRow {
                Text("KAIST ID").foregroundStyle(.secondary)
                Text(model.controller.settings.username).textSelection(.enabled)
            }
            GridRow {
                Text("KAIST password").foregroundStyle(.secondary)
                Text("Saved in your login Keychain")
            }
            GridRow {
                Text("Realm").foregroundStyle(.secondary)
                Text(model.controller.settings.realm)
            }
        }
        changeButton
    }

    private var changeButton: some View {
        HStack {
            Spacer()
            Button("Change Account or Password…") { loadSaved(); changing = savedAccount }.action()
        }
    }

    /// The form under its own name, after the person chose to change the saved account.
    @ViewBuilder private var change: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Change the account or password").textRole(.sectionHeading)
            Text("Only to use another KAIST ID or realm, or a changed KAIST password. Saving needs the KAIST password, "
                 + "also when only the ID or realm changes.")
                .textRole(.sentence).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        form
        Text("Saving a password for this account keeps a working tunnel connected. Changing the KAIST ID or realm starts a new connection.")
            .textRole(.note).foregroundStyle(.secondary)
    }

    private var form: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
            GridRow {
                Text("KAIST ID")
                TextField("KAIST ID", text: $username).labelsHidden()
            }
            GridRow {
                Text("KAIST password")
                SecureField("", text: $password).accessibilityLabel("KAIST password")
            }
            GridRow {
                Text("Realm")
                Picker("Realm", selection: $realm) {
                    ForEach(["KAIST Members", "Visitors", "Graduates"], id: \.self) { Text($0) }
                }.labelsHidden()
            }
        }
    }

    /// The fields show the saved account, and no password.
    private func loadSaved() {
        username = model.controller.settings.username
        realm = model.controller.settings.realm
        password = ""
    }

    private func stopEditing() {
        changing = nil
        loadSaved()
    }

    /// The most lines a result sentence takes, such as a Keychain error.
    static let resultLines = 2

    /// Another account while a sign-in waits for its SMS code would start a second request.
    private var changesAccountDuringSMS: Bool {
        let typed = Account(username: username.trimmingCharacters(in: .whitespacesAndNewlines), realm: realm)
        return typed != Account(username: model.controller.settings.username, realm: model.controller.settings.realm)
            && !model.controller.display.actions.contains(.changeAccount)
    }

    private func saveAccount() {
        // The result shows as Account's feedback.
        guard (try? model.saveAccount(username: username, password: password, realm: realm)) != nil else { return }
        password = ""
        changing = nil
    }
}
