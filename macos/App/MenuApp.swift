// The app delegate: the menu bar shield, the Dock icon, the status panel and window, and the windows they open.
// Closing the panel or the window does not stop renewal.
//
// launchd owns the running app: the login item `local.auto-kvpn.app` restarts it after any exit that the
// person did not choose, such as a crash or the "Quit & Reopen" that System Settings sends after a privacy
// change. Only Quit and Disconnect ends it until the next login. A copy opened from Finder or by `open`
// hands over to launchd at once, so there is never a second, unmanaged copy.
import AppKit
import Combine
import Darwin
import SwiftUI
import UserNotifications

/// The app delegate. See the file's purpose above.
@MainActor
final class MenuApp: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private var item: NSStatusItem!
    private var controller: Controller!
    private var notifier: Notifier?
    private var notificationPolicy = NotificationPolicy()
    private let server = LocalServer()
    private var quitRequested = false
    private var instanceLock: Int32 = -1
    private var settingsWindow: NSWindow?
    private var setup: SetupModel!
    private var status: StatusPresenter!
    private var presence: PresenceApplier!
    private var emailPrompt = EmailPrompt()
    private var emailPanel: EmailCodePanel?
    private var codeEntry: (prompt: WorkID<PromptWork>, alert: NSAlert)?
    private let displayPreferences = DisplayPreferences()
    private let activityStore = ActivityStore()
    private var activityUpdates: AnyCancellable?
    private var iconStyleUpdates: AnyCancellable?
    private var presenceUpdates: AnyCancellable?
    private var appearanceUpdates: AnyCancellable?
    /// Whether this launch is the person's, from Finder or Spotlight, rather than a login or launchd's restart.
    private var openedByPerson = false
    private var administratorError = "The administrator operation could not be completed."

    static let loginItem = "local.auto-kvpn.app"
    static let loginItemPlist = NSHomeDirectory() + "/Library/LaunchAgents/local.auto-kvpn.app.plist"

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try FileManager.default.createDirectory(atPath: AccountSettings.directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            // Another copy is running and serving: this one leaves without asking launchd to restart it.
            guard try takeInstanceLock() else { exit(0) }
            var account = AccountSettings.load()
            account.emailDelivery = UserDefaults.standard.bool(forKey: AccountSettings.emailKey)
            if CommandLine.arguments.contains("--disconnect") {
                account.desired = false
                try account.save()
            }
            var handOver: LaunchdHandOver?
            if ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] != Self.loginItem {
                OpenRequest.mark()
                handOver = try handOverToLaunchd()
                if handOver == .leave { exit(0) }
            }
            // Started by launchd for this person's open, or a copy that runs by itself without a login item.
            openedByPerson = OpenRequest.consume()
            controller = Controller(settings: account, recordActivity: activityStore.record)
            // A copy that launchd refused to start keeps working for this run, so the diagnostic messages say so
            // rather than Setup, whose items are what a connection needs.
            if let diagnostic = handOver?.diagnostic { controller.note(diagnostic) }
            let notificationSender = Notifier(delegate: self)
            notifier = notificationSender
            setup = SetupModel(controller: controller, sendTestAlert: notificationSender.sendTest)
            setup.launchedAfterInstallation = InstallationNotice.consume()
            setup.perform = { [weak self] fix in self?.perform(fix) }
            setup.showStatus = { [weak self] in self?.showStatusFromSettings() }
            setup.remove = { [weak self] in self?.remove() }
            setup.checked = { [weak self] in self?.setupChecked() }
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            presence = PresenceApplier(item: item)
            presence.apply(displayPreferences.presence)
            status = StatusPresenter(preferences: displayPreferences, readSnapshot: { [unowned self] in
                readStatus()
            }, perform: { [weak self] command in self?.performMenuCommand(command) }, staleAction: { [weak self] in
                DispatchQueue.main.async { self?.show("The connection changed. Choose the current action.") }
            }, prepare: { [weak self] in
                guard let self else { return }
                controller.refresh()
                if Date().timeIntervalSince(setup.checkedAt) > 30 { setup.refresh() }
            })
            // Applied now and at each change, without a restart.
            appearanceUpdates = displayPreferences.$appearance.sink { [weak self] choice in
                self?.applyAppearance(choice)
            }
            activityUpdates = activityStore.$recentProblems.dropFirst().sink { [weak self] _ in
                // The publisher fires before its value is assigned.
                DispatchQueue.main.async { self?.status.update() }
            }
            iconStyleUpdates = displayPreferences.$iconStyle.dropFirst().sink { [weak self] style in
                guard let self, item != nil else { return }
                updateShield(style: style)
            }
            // The choice applies at once, without a restart.
            presenceUpdates = displayPreferences.$presence.dropFirst().sink { [weak self] choice in
                self?.applyPresence(choice)
            }
            item.button?.target = self
            item.button?.action = #selector(toggleStatus)
            NSApp.mainMenu = mainMenu()
            controller.changed = { [weak self] in
                self?.update()
                self?.finishQuitIfPossible()
            }
            try server.start(path: appSocket, owner: getuid()) { [weak self] line, _ in
                let reply: CommandReply
                if let line, let body = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
                    reply = DispatchQueue.main.sync { self?.controller.handle(body) ?? .error("App is stopping.") }
                } else { reply = .error("Invalid or incomplete request.") }
                return reply.encoded()
            }
            update()
            if !setup.launchedAfterInstallation && UserDefaults.standard.bool(forKey: "settingsOpenAtExit") {
                showSettings(tab: nil)
            }
            setup.refresh()
        } catch {
            let alert = NSAlert()
            alert.messageText = "Auto KVPN could not start"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            exit(0)
        }
    }

    /// Starts the login item, loading it first if it was unloaded (`LaunchdHandOver`). Without a login item, for
    /// example in a build run from its folder, this copy keeps running by itself.
    private func handOverToLaunchd() throws -> LaunchdHandOver {
        guard FileManager.default.fileExists(atPath: Self.loginItemPlist) else { return .noLoginItem }
        Darwin.close(instanceLock)
        return try LaunchdHandOver.ask(domain: "gui/\(getuid())", label: Self.loginItem, plist: Self.loginItemPlist,
                                       launchctl: { try execute("/bin/launchctl", $0) }, takeLock: takeInstanceLock)
    }

    /// A duplicate owner is normal. A disk or permission failure must be reported instead of silently exiting.
    private func takeInstanceLock() throws -> Bool {
        instanceLock = Darwin.open(AccountSettings.directory + "/app.lock", O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard instanceLock >= 0 else {
            throw KVPNError.message("Auto KVPN cannot open its app lock. Check permissions and free space in " + AccountSettings.directory + ".")
        }
        if flock(instanceLock, LOCK_EX | LOCK_NB) == 0 { return true }
        let duplicate = errno == EWOULDBLOCK
        Darwin.close(instanceLock)
        instanceLock = -1
        if duplicate { return false }
        throw KVPNError.message("Auto KVPN could not establish a single app owner. Check permissions in " + AccountSettings.directory + ".")
    }

    /// Any end the person did not choose exits with EX_TEMPFAIL, so launchd starts the app again.
    func applicationWillTerminate(_ notification: Notification) {
        if !quitRequested { exit(EX_TEMPFAIL) }
    }

    /// A Quit from the Dock asks first, while the app has a Dock icon.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard item != nil else { return .terminateNow }
        switch displayPreferences.presence.termination(quitChosen: quitRequested, systemEnding: systemIsEnding) {
        case .terminate: return .terminateNow
        case .ask:
            confirmQuit()
            // A confirmed quit terminates again once the helper confirms the disconnect.
            return .terminateCancel
        }
    }

    /// Whether the terminate request is macOS's own at logout, restart or shutdown, which carries a quit reason.
    private var systemIsEnding: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventClass == kCoreEventClass, event.eventID == kAEQuitApplication else { return false }
        return event.attributeDescriptor(forKeyword: kAEQuitReason) != nil
    }

    /// Closing the window keeps the app and the connection running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// ⌘Q and the Dock's Quit: "Quit Auto KVPN and disconnect KVPN?"
    @objc private func confirmQuit() {
        NSApp.activate(ignoringOtherApps: true)
        if AppPresence.quitConfirmation(controller.display.quit).runModal() == .alertSecondButtonReturn { quit() }
    }

    /// The Dock icon's menu: Connect or Disconnect, Renew Session… and Settings…, enabled from the display it
    /// was built from, and acting only while the current display still offers the same.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let shown = readStatus()
        let menu = NSMenu()
        menu.autoenablesItems = false
        for entry in DockMenuItem.items(shown.display, readiness: shown.readiness) {
            let item = NSMenuItem(title: entry.title, action: #selector(dockMenuItemChosen(_:)), keyEquivalent: "")
            item.target = self
            item.isEnabled = entry.command != nil
            item.representedObject = DockMenuChoice(command: entry.command, shown: shown)
            menu.addItem(item)
        }
        return menu
    }

    /// What a Dock menu item carries: its command and the status the menu showed.
    private final class DockMenuChoice {
        let command: StatusCommand?
        let shown: StatusSnapshot
        init(command: StatusCommand?, shown: StatusSnapshot) {
            self.command = command
            self.shown = shown
        }
    }

    @objc private func dockMenuItemChosen(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? DockMenuChoice, let command = choice.command else { return }
        status.activate(command, from: choice.shown)
    }

    /// The menu bar of a Dock app: the app menu with a Quit that asks first, Edit for text fields, and Window.
    /// An accessory app shows no menu bar, but its key equivalents, such as ⌘Q, still work.
    private func mainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu(title: "Auto KVPN")
        app.addItem(withTitle: "About Auto KVPN", action: #selector(about), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Auto KVPN", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Auto KVPN", action: #selector(confirmQuit), keyEquivalent: "q").target = self
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(.separator())
        window.addItem(withTitle: "Status", action: #selector(showStatusWindow), keyEquivalent: "").target = self
        for menu in [app, edit, window] {
            main.addItem(withTitle: menu.title, action: nil, keyEquivalent: "").submenu = menu
        }
        NSApp.windowsMenu = window
        return main
    }

    @objc private func showStatusWindow() { showConnectionStatus() }

    /// The first run and each installation open Setup once its first check round has answered. In the
    /// Dock, a login launch opens the window only when something needs the person. Login and renewal
    /// update the shield.
    private var checkedOnce = false
    private func setupChecked() {
        update()
        guard !checkedOnce else { return }
        checkedOnce = true
        if displayPreferences.presence.showsWindowAtLaunch(openedByPerson: openedByPerson, mover: controller.display.mover,
                                                           readiness: setup.readiness) {
            status.showWindow()
        }
        if setup.opensAtLaunch { showSettings(tab: "setup") }
    }

    private func readStatus() -> StatusSnapshot {
        var snapshot = StatusSnapshot(controller)
        snapshot.readiness = setup.readiness
        snapshot.recentProblems = activityStore.recentProblems
        return snapshot
    }

    private func updateShield(style: StatusIconStyle) {
        let blocker = setup.readiness.connectBlocker
        let display = controller.display
        let shield = ShieldStatus(display, missingSetup: blocker != nil)
        presence.show(shield, detail: shield.needsSetup ? blocker?.shortfall.detail ?? "" : display.sentence, style: style)
    }

    /// Applies a new Show Auto KVPN in choice: the policy and the shield, then the window and the Dock icon.
    private func applyPresence(_ choice: AppPresence) {
        switch presence.apply(choice) {
        case .show: status.showWindow()
        case .close: status.closeWindow()
        case .keep: break
        }
        updateShield(style: displayPreferences.iconStyle)
    }

    /// The one place the Appearance setting takes effect: every window and alert through the app, and the panel.
    /// The menu bar shield keeps the menu bar's appearance (see Palette).
    private func applyAppearance(_ choice: AppearanceChoice) {
        NSApp.appearance = choice.appearance
        // The panel hangs from the shield, so without its own appearance it could take the menu bar's.
        status.popover.appearance = choice.appearance
    }

    private func update() {
        guard item != nil else { return }
        status?.update()
        updateShield(style: displayPreferences.iconStyle)
        let display = controller.display
        let email = controller.settings.emailDelivery
        if emailPrompt.update(display, email: email) {
            emailPanel?.dismiss()
            emailPanel = nil
            if let prompt = emailPrompt.current, let deadline = display.codeDeadline {
                let panel = EmailCodePanel(deadline: deadline) { [weak self] digits in
                    guard let self else { return }
                    // Submission can synchronously clear the old prompt. Show the current result, including
                    // a separate consent step when the account has another active session.
                    do { try controller.submitCode(digits, for: prompt) }
                    catch { controller.refresh() }
                    if !status.isOpen { showConnectionStatus() }
                }
                emailPanel = panel
                panel.show(focus: false)
            }
        }
        let alert = notificationPolicy.alert(display, requested: controller.settings.desired, now: Date(), email: email)
        notifier?.show(alert, availability: setup.alertAvailability) { [weak self] detail in
            self?.controller.note(detail)
        }
        if settingsWindow?.isVisible == true {
            setup.activity = controller.activity.reversed()
            setup.connectionChanged()
        }
        if let codeEntry, display.codePrompt != codeEntry.prompt, NSApp.modalWindow === codeEntry.alert.window {
            NSApp.abortModal()
        }
    }

    // MARK: Fixes

    @objc private func toggleStatus() {
        guard let button = item.button else { return }
        status.toggle(from: button)
    }

    private func performMenuCommand(_ command: StatusCommand) {
        switch command {
        case .fix(.allowKeychainAccess), .readinessFix(_, .allowKeychainAccess):
            // The panel shows lasting access by itself. Any other outcome is said where the person clicked, because
            // Account's sentence is in another window.
            let outcome = setup.allowKeychainAccess()
            if outcome != .lasting { show(outcome.sentence) }
        case .act(let action): perform(action)
        case .fix(let fix): perform(fix)
        case .readinessFix(_, let fix): perform(fix)
        case .setEmailDelivery(let enabled): setup.setEmailDelivery(enabled)
        case .openSetup: showSettings(tab: "setup")
        case .settings: openSettings()
        case .activity: showSettings(tab: "activity")
        case .recentProblems: activityStore.loadRecentProblems()
        case .help: help()
        case .about: about()
        // The status view's quit control is one click away, so a quit that costs something asks first.
        case .quit: if controller.display.quit == .nothing { quit() } else { confirmQuit() }
        }
    }

    /// A control of `Display.actions`. The controller acts only while the display still offers it.
    private func perform(_ action: Action) {
        switch action {
        case .connect: controller.connect()
        case .end: controller.disconnect()
        case .retryNow: controller.retryNow()
        case .signInAgain: controller.signInAgain()
        case .renewSession(let times): controller.renewSession(times)
        case .replaceOtherSession(let signIn): controller.replaceOtherSession(signIn)
        case .enterCode(let prompt): enterCode(prompt)
        case .compareRoutes: controller.compareRoutes { [weak self] in self?.status.update() }
        case .changeAccount: showSettings(tab: "account")
        }
    }

    /// A fix from the panel or Setup. A fix that is a control of the machine acts through the current display.
    private func perform(_ fix: Fix) {
        switch fix {
        case .enterCode, .replaceSession, .restartReplacement:
            if let action = controller.display.action(for: fix) { perform(action) }
        case .fullDiskAccess:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
        case .messages: NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Messages.app"))
        case .account: showSettings(tab: "account")
        case .signInPage:
            // A captive network answers this page with its own sign-in page.
            NSWorkspace.shared.open(URL(string: "http://captive.apple.com/hotspot-detect.html")!)
        case .networkSettings: NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!)
        case .restartHelper: restartHelper()
        case .reinstall:
            if let url = Bundle.main.url(forResource: "installation", withExtension: "html") { NSWorkspace.shared.open(url) }
        case .allowNotifications:
            // macOS asks in its own prompt, after which the window that asked comes back.
            let returnToWindow = HandOff.app.returnLater()
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] _, _ in
                DispatchQueue.main.async {
                    returnToWindow()
                    self?.setup.refresh()
                }
            }
        case .notificationSettings:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
        // From Setup, whose password item shows the outcome.
        case .allowKeychainAccess: setup.allowKeychainAccess()
        }
    }

    /// Restart the installed system helper. macOS asks for an administrator in its own dialog.
    private func restartHelper() {
        let commands = "/bin/launchctl bootstrap system /Library/LaunchDaemons/local.auto-kvpn.helper.plist 2>/dev/null; "
            + "/bin/launchctl kickstart -k system/local.auto-kvpn.helper"
        if administrator(commands, prompt: "Auto KVPN restarts its system helper.") {
            controller.retryNow()
        } else {
            show(administratorError + " If the helper still does not answer, run ./scripts/install.sh again in the folder you cloned Auto KVPN into.")
        }
    }

    /// Remove the app, its helper and its login item. The account and Keychain password stay.
    private func remove() {
        let alert = NSAlert()
        alert.messageText = "Remove Auto KVPN?"
        alert.informativeText = "This disconnects and removes the app, its system helper and its login item. Your KAIST account "
            + "settings and the Keychain password stay. Check permissions again after reinstalling."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        // Only the protected installed payload may run with administrator privileges.
        let script = helperRoot + "/uninstall-system.sh"
        guard FileManager.default.fileExists(atPath: script) else {
            show("The installed removal script is missing. In Terminal, run ./scripts/uninstall.sh in the folder you cloned Auto KVPN into.")
            return
        }
        controller.disconnect()
        if administrator("/bin/bash '\(script)' \(getuid())", prompt: "Auto KVPN removes itself.") {
            quitRequested = true
            NSApp.terminate(nil)
        }
        else { show("Auto KVPN was not removed. " + administratorError) }
    }

    /// Runs fixed commands as root after macOS asks for an administrator. Returns whether they succeeded.
    private func administrator(_ commands: String, prompt: String) -> Bool {
        let escaped = commands.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        var error: NSDictionary?
        NSApp.activate(ignoringOtherApps: true)
        guard let script = NSAppleScript(source: "do shell script \"\(escaped)\" with prompt \"\(prompt)\" with administrator privileges") else {
            administratorError = "The administrator dialog could not be created."
            return false
        }
        // macOS's administrator dialog is another process, so the window that asked comes back after it.
        HandOff.app.returning { _ = script.executeAndReturnError(&error) }
        administratorError = error?[NSAppleScript.errorMessage] as? String ?? "The administrator operation could not be completed."
        return error == nil
    }

    /// A notification click brings the current action into view for review.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let isConnection = response.notification.request.identifier == Notifier.connectionIdentifier
        DispatchQueue.main.async { [self] in
            if isConnection,
               let prompt = controller.display.codePrompt, prompt == emailPrompt.current {
                enterCode(prompt)
            } else {
                showConnectionStatus()
            }
            completionHandler()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    // MARK: Commands

    @objc private func openSettings() { showSettings(tab: nil) }
    /// A click on the Dock icon, or opening the app from Finder or Spotlight while it runs.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard item != nil else { return true }
        switch displayPreferences.presence.reopenShows(connectBlocked: setup.readiness.connectBlocker != nil) {
        case .window: status.showWindow()
        case .setup: showSettings(tab: "setup")
        case .panel: showConnectionStatus()
        }
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if checkedOnce { setup.refresh() }
    }

    /// The current status in the window when the app has one, otherwise in the panel at the shield.
    private func showConnectionStatus() {
        guard let button = item?.button else { return }
        switch displayPreferences.presence.statusSurface {
        case .window: status.showWindow()
        case .panel:
            NSApp.activate(ignoringOtherApps: true)
            if !status.show(from: button) { showSettings(tab: "setup") }
        }
    }

    private func showStatusFromSettings() {
        settingsWindow?.close()
        showConnectionStatus()
    }

    private func showSettings(tab: String?) {
        if let tab { setup.tab = tab }
        setup.refresh()
        if settingsWindow == nil {
            let window = SettingsLayout.makeWindow(model: setup, preferences: displayPreferences, activityStore: activityStore)
            settingsWindow = window
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                UserDefaults.standard.set(false, forKey: "settingsOpenAtExit")
                MainActor.assumeIsolated {
                    self?.setup.endFeedback()
                }
            }
        }
        // Reopened after System Settings' Quit & Reopen, which a Full Disk Access change asks for.
        UserDefaults.standard.set(true, forKey: "settingsOpenAtExit")
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// The code dialog for the prompt the person saw. It shows until when the code is accepted, and
    /// closes when the prompt ends.
    private func enterCode(_ prompt: WorkID<PromptWork>) {
        guard codeEntry == nil, controller.display.codePrompt == prompt else { return }
        if controller.settings.emailDelivery {
            guard prompt == emailPrompt.current else { return }
            emailPanel?.show(focus: true)
            return
        }
        let dialog = CodeDialog(deadline: controller.display.codeDeadline, now: Date())
        let alert = dialog.alert
        let code = dialog.field
        let deadline = dialog.deadline
        NSApp.activate(ignoringOtherApps: true)
        codeEntry = (prompt, alert)
        var cancelled = false
        while controller.display.codePrompt == prompt {
            let response = alert.runModal()
            if response != .alertFirstButtonReturn {
                cancelled = controller.display.codePrompt == prompt
                break
            }
            do { try controller.submitCode(code.stringValue, for: prompt); break }
            catch { alert.informativeText = error.localizedDescription + deadline }
        }
        codeEntry = nil
        code.stringValue = ""
        alert.window.orderOut(nil)
        if !cancelled, !status.isOpen { showConnectionStatus() }
    }

    @objc private func about() {
        let info = Bundle.main.infoDictionary ?? [:]
        let credits = NSAttributedString(
            string: "Keeps a KAIST KVPN connection and renews it until you disconnect.\n"
                + "Not the official KAIST client. MIT License. Uses OpenConnect.\n"
                + "github.com/sangjinlee1012/auto-kvpn",
            attributes: [.font: TextRole.Drawing.credits,
                         .foregroundColor: Palette.Drawing.secondaryText])
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: applicationVersion,
            .version: info["AutoKVPNCommit"] as? String ?? "local build",
            .credits: credits])
    }

    @objc private func help() {
        if let url = Bundle.main.url(forResource: "usage", withExtension: "html") { NSWorkspace.shared.open(url) }
    }

    @objc private func quit() {
        quitRequested = true
        controller.disconnect()
        finishQuitIfPossible()
    }

    private func finishQuitIfPossible() {
        guard quitRequested else { return }
        let display = controller.display
        if controller.disconnectConfirmed { NSApp.terminate(nil) }
        else if display.mover.asksPerson {
            quitRequested = false
            let alert = NSAlert()
            alert.messageText = "The tunnel may still be running"
            alert.informativeText = display.sentence + " Quit anyway only if you accept that the tunnel may still be running."
            alert.addButton(withTitle: "Keep Open")
            alert.addButton(withTitle: "Quit Anyway")
            if alert.runModal() == .alertSecondButtonReturn {
                quitRequested = true
                NSApp.terminate(nil)
            }
        }
    }

    private func show(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Auto KVPN"
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

@main
struct AppMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = MenuApp()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
