// The menu bar item, its menu and the windows it opens. Closing the menu does not stop renewal.
//
// launchd owns the running app: the login item `local.auto-kvpn.app` restarts it after any exit that the
// person did not choose, such as a crash or the "Quit & Reopen" that System Settings sends after a privacy
// change. Only Quit and Disconnect ends it until the next login. A copy opened from Finder or by `open`
// hands over to launchd at once, so there is never a second, unmanaged copy.
import AppKit
import Darwin
import SwiftUI
import UserNotifications

final class MenuApp: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var item: NSStatusItem!
    private var controller: Controller!
    private var notifier: Notifier?
    private var notificationPolicy = NotificationPolicy()
    private let server = LocalServer()
    private var quitRequested = false
    private var instanceLock: Int32 = -1
    private var settingsWindow: NSWindow?
    private var setup: SetupModel!
    private var card: NSHostingView<StatusCard>?
    private var administratorError = "The administrator operation could not be completed."

    static let loginItem = "local.auto-kvpn.app"
    static let loginItemPlist = NSHomeDirectory() + "/Library/LaunchAgents/local.auto-kvpn.app.plist"

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try FileManager.default.createDirectory(atPath: AccountSettings.directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            instanceLock = Darwin.open(AccountSettings.directory + "/app.lock", O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
            // Another copy is running and serving: this one leaves without asking launchd to restart it.
            guard instanceLock >= 0, flock(instanceLock, LOCK_EX | LOCK_NB) == 0 else { exit(0) }
            var account = AccountSettings.load()
            if CommandLine.arguments.contains("--disconnect") {
                account.desired = false
                try account.save()
            }
            if ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] != Self.loginItem, handOverToLaunchd() { exit(0) }
            controller = Controller(settings: account)
            setup = SetupModel(controller: controller)
            setup.perform = { [weak self] fix in self?.perform(fix) }
            setup.remove = { [weak self] in self?.remove() }
            setup.checked = { [weak self] in self?.setupChecked() }
            notifier = Notifier(delegate: self)
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            controller.changed = { [weak self] in
                self?.update()
                self?.finishQuitIfPossible()
            }
            try server.start(path: appSocket, owner: getuid()) { [weak self] body, _ in
                DispatchQueue.main.sync { self?.controller.handle(body) ?? ["error": "App is stopping."] }
            }
            update()
            if UserDefaults.standard.bool(forKey: "settingsOpenAtExit") { showSettings(tab: nil) }
            setup.refresh()
            // Ask once on first launch. Declining leaves all guidance available in the menu.
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                guard settings.authorizationStatus == .notDetermined else { return }
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                    DispatchQueue.main.async { [weak self] in self?.setup.refresh() }
                }
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Auto KVPN could not start"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            exit(0)
        }
    }

    /// Starts the login item, loading it first if it was unloaded. Returns false when there is none to start,
    /// for example in a build run from its folder, and this copy then keeps running by itself.
    private func handOverToLaunchd() -> Bool {
        guard FileManager.default.fileExists(atPath: Self.loginItemPlist) else { return false }
        Darwin.close(instanceLock)
        let domain = "gui/\(getuid())"
        if (try? execute("/bin/launchctl", ["kickstart", "\(domain)/\(Self.loginItem)"]))?.0 == 0 { return true }
        if (try? execute("/bin/launchctl", ["bootstrap", domain, Self.loginItemPlist]))?.0 == 0 { return true }
        instanceLock = Darwin.open(AccountSettings.directory + "/app.lock", O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        return instanceLock < 0 || flock(instanceLock, LOCK_EX | LOCK_NB) != 0
    }

    /// Any end the person did not choose exits with EX_TEMPFAIL, so launchd starts the app again.
    func applicationWillTerminate(_ notification: Notification) {
        if !quitRequested { exit(EX_TEMPFAIL) }
    }

    func menuWillOpen(_ menu: NSMenu) {
        controller.refresh()
        if Date().timeIntervalSince(setup.checkedAt) > 30 { setup.refresh() }
        update()
    }

    /// The first check after launch opens Setup when a step is missing, so a new installation or an upgrade
    /// that lost a permission says what to do instead of showing a silent icon.
    private var checkedOnce = false
    private func setupChecked() {
        update()
        guard !checkedOnce else { return }
        checkedOnce = true
        if setup.missing != nil { showSettings(tab: "setup") }
    }

    private func row(_ title: String, action: Selector? = nil, key: String = "") -> NSMenuItem {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: key)
        row.target = action == nil ? nil : self
        row.isEnabled = action != nil
        return row
    }

    private func update() {
        guard let menu = item?.menu else { return }
        let state = controller.connection
        item.button?.image = NSImage(systemSymbolName: state.symbol, accessibilityDescription: "Auto KVPN: \(state.title)")
        item.button?.image?.isTemplate = true
        item.button?.toolTip = "Auto KVPN: \(state.title). \(controller.message)"

        var snapshot = StatusSnapshot(controller)
        snapshot.setup = setup.missing
        if let card { card.rootView = StatusCard(snapshot: snapshot) } else { card = NSHostingView(rootView: StatusCard(snapshot: snapshot)) }
        card?.frame.size = card?.fittingSize ?? .zero
        menu.removeAllItems()
        let header = NSMenuItem()
        header.view = card
        menu.addItem(header)
        menu.addItem(.separator())
        if let fix = controller.finding?.fix { menu.addItem(row(fix.title, action: #selector(performFix))) }
        if controller.awaitingCode && controller.finding?.fix != .enterCode {
            menu.addItem(row(Fix.enterCode.title, action: #selector(enterCode)))
        }
        if setup.missing != nil { menu.addItem(row("Finish Setup…", action: #selector(openSetup))) }
        if controller.settings.desired && [.waiting, .needsYou].contains(state) {
            menu.addItem(row("Retry Now", action: #selector(retry)))
        }
        menu.addItem(row(controller.needsDisconnect ? "Disconnect" : "Connect", action: #selector(toggle)))
        menu.addItem(.separator())
        menu.addItem(row("Settings…", action: #selector(openSettings), key: ","))
        menu.addItem(row("Auto KVPN Help", action: #selector(help)))
        menu.addItem(row("About Auto KVPN", action: #selector(about)))
        menu.addItem(.separator())
        menu.addItem(row("Quit and Disconnect", action: #selector(quit), key: "q"))

        let alert = notificationPolicy.alert(connection: state, message: controller.message, finding: controller.finding,
                                             requested: controller.settings.desired, now: Date())
        notifier?.show(alert, resolved: state == .connected || !controller.settings.desired)
        if settingsWindow?.isVisible == true { setup.activity = controller.activity.reversed() }
    }

    // MARK: Fixes

    @objc private func performFix() { if let fix = controller.finding?.fix { perform(fix) } }

    private func perform(_ fix: Fix) {
        switch fix {
        case .enterCode: enterCode()
        case .fullDiskAccess:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
        case .messages: NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Messages.app"))
        case .account: showSettings(tab: "account")
        case .signInPage:
            // A captive network answers this page with its own sign-in page.
            NSWorkspace.shared.open(URL(string: "http://captive.apple.com/hotspot-detect.html")!)
        case .networkSettings: NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension")!)
        case .repairHelper: repairHelper()
        case .reinstall:
            if let url = Bundle.main.url(forResource: "installation", withExtension: "html") { NSWorkspace.shared.open(url) }
        case .replaceSession: controller.replaceOtherSession()
        }
    }

    /// Restart the installed system helper. macOS asks for an administrator in its own dialog.
    private func repairHelper() {
        let commands = "/bin/launchctl bootstrap system /Library/LaunchDaemons/local.auto-kvpn.helper.plist 2>/dev/null; "
            + "/bin/launchctl kickstart -k system/local.auto-kvpn.helper"
        if administrator(commands, prompt: "Auto KVPN restarts its system helper.") {
            controller.retryNow()
        } else {
            show(administratorError + " Install Auto KVPN again with ./scripts/install.sh in its folder if the helper still does not answer.")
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
            show("The installed removal script is missing. Run ./scripts/uninstall.sh in the project folder in Terminal.")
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
        script.executeAndReturnError(&error)
        administratorError = error?[NSAppleScript.errorMessage] as? String ?? "The administrator operation could not be completed."
        return error == nil
    }

    /// A notification click does what the menu offers first for the current state.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { [self] in
            if let fix = controller.finding?.fix, fix != .replaceSession { perform(fix) } else { item.button?.performClick(nil) }
            completionHandler()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    // MARK: Commands

    @objc private func toggle() { controller.needsDisconnect ? controller.disconnect() : controller.connect() }
    @objc private func retry() { controller.retryNow() }
    @objc private func openSettings() { showSettings(tab: nil) }
    @objc private func openSetup() { showSettings(tab: "setup") }

    private func showSettings(tab: String?) {
        if let tab { setup.tab = tab }
        setup.refresh()
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: setup)))
            window.title = "Auto KVPN Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                UserDefaults.standard.set(false, forKey: "settingsOpenAtExit")
            }
        }
        // Reopened after System Settings' Quit & Reopen, which a Full Disk Access change asks for.
        UserDefaults.standard.set(true, forKey: "settingsOpenAtExit")
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func enterCode() {
        let alert = NSAlert()
        alert.messageText = "Enter the verification code"
        alert.informativeText = "Type the six-digit code from the SMS that KAIST just sent to your phone."
        let code = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 270, height: 26))
        alert.accessoryView = code
        alert.addButton(withTitle: "Submit")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = code
        while alert.runModal() == .alertFirstButtonReturn {
            do { try controller.submitCode(code.stringValue); break }
            catch { show(error.localizedDescription) }
        }
        code.stringValue = ""
    }

    @objc private func about() {
        let info = Bundle.main.infoDictionary ?? [:]
        let credits = NSAttributedString(
            string: "Keeps a KAIST KVPN connection and renews it until you disconnect.\n"
                + "Not the official KAIST client. MIT License. Uses OpenConnect.\n"
                + "github.com/sangjinlee1012/auto-kvpn",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                         .foregroundColor: NSColor.secondaryLabelColor])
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
        if controller.disconnectConfirmed { NSApp.terminate(nil) }
        else if controller.connection == .needsYou {
            quitRequested = false
            let alert = NSAlert()
            alert.messageText = "The tunnel may still be running"
            alert.informativeText = controller.message + " Quit anyway only if you accept that the tunnel may still be running."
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
