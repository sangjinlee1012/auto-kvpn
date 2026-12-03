// Native status-item interface. Closing the menu does not stop renewal.
import AppKit
import Darwin
import UserNotifications

final class MenuApp: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var item: NSStatusItem!
    private var controller: Controller!
    private var notifier: Notifier?
    private var notificationPolicy = NotificationPolicy()
    private let server = LocalServer()
    private var quitRequested = false
    private var instanceLock: Int32 = -1

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            try FileManager.default.createDirectory(atPath: AccountSettings.directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            instanceLock = Darwin.open(AccountSettings.directory + "/app.lock", O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
            guard instanceLock >= 0, flock(instanceLock, LOCK_EX | LOCK_NB) == 0 else { NSApp.terminate(nil); return }
            var account = AccountSettings.load()
            if CommandLine.arguments.contains("--disconnect") {
                account.desired = false
                try account.save()
            }
            controller = Controller(settings: account)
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
        } catch {
            let alert = NSAlert()
            alert.messageText = "Auto KVPN could not start"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    func menuWillOpen(_ menu: NSMenu) { controller.refresh(); update() }

    private func row(_ title: String, action: Selector? = nil) -> NSMenuItem {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: "")
        row.target = action == nil ? nil : self
        row.isEnabled = action != nil
        return row
    }

    private func update() {
        guard let menu = item?.menu else { return }
        let symbols = ["off": "network.slash", "connected": "checkmark.shield.fill", "waiting": "pause.circle",
                       "attention": "exclamationmark.shield", "code": "message.badge", "authenticating": "key",
                       "recovering": "arrow.triangle.2.circlepath", "stopping": "arrow.triangle.2.circlepath"]
        let titles = ["off": "Disconnected", "connected": "Connected", "waiting": "Waiting", "attention": "Action needed",
                      "code": "Verification code", "authenticating": "Signing in", "recovering": "Reconnecting", "stopping": "Disconnecting"]
        let title = titles[controller.state] ?? "Auto KVPN"
        item.button?.image = NSImage(systemSymbolName: symbols[controller.state] ?? "network", accessibilityDescription: "Auto KVPN: \(title)")
        item.button?.image?.isTemplate = true
        item.button?.toolTip = "Auto KVPN: \(title). \(controller.detail)"
        menu.removeAllItems()
        menu.addItem(row("Auto KVPN · \(title)"))
        let explanation = row("")
        let label = NSTextField(wrappingLabelWithString: controller.detail)
        label.font = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        let textHeight = ceil(label.attributedStringValue.boundingRect(
            with: NSSize(width: 306, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]).height) + 4
        label.frame = NSRect(x: 14, y: 8, width: 306, height: textHeight)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 334, height: textHeight + 16))
        view.addSubview(label)
        explanation.view = view
        menu.addItem(explanation)
        if let expiry = controller.tunnel["expires_at"] as? Double, expiry > Date().timeIntervalSince1970 {
            let minutes = max(0, Int((expiry - Date().timeIntervalSince1970) / 60))
            menu.addItem(row("Next renewal: \(minutes / 60)h \(minutes % 60)m"))
        }
        if let address = controller.tunnel["address"] as? String, !address.isEmpty { menu.addItem(row("VPN address: \(address)")) }
        menu.addItem(row(controller.settings.desired ? "Automatic renewal: on" : "Automatic renewal: off"))
        menu.addItem(.separator())
        if let action = controller.action { menu.addItem(row(Self.title(of: action), action: #selector(performAction))) }
        menu.addItem(row(controller.needsDisconnect ? "Disconnect" : "Connect", action: #selector(toggle)))
        if controller.state == "code" { menu.addItem(row("Enter Verification Code…", action: #selector(enterCode))) }
        if controller.settings.desired && (["attention", "waiting", "recovering"].contains(controller.state)
                                           || (controller.state == "code" && !controller.automaticCode)) {
            menu.addItem(row("Retry Now", action: #selector(retry)))
        }
        menu.addItem(.separator())
        if controller.action != .account { menu.addItem(row("Account Settings…", action: #selector(settings))) }
        menu.addItem(row("Recent Events…", action: #selector(events)))
        menu.addItem(row("Help and Limitations", action: #selector(help)))
        menu.addItem(.separator())
        menu.addItem(row("About Auto KVPN", action: #selector(about)))
        menu.addItem(row("Quit and Disconnect", action: #selector(quit)))
        let alert = notificationPolicy.alert(state: controller.state, detail: controller.detail,
            automaticCode: controller.automaticCode, desired: controller.settings.desired,
            online: controller.isOnline, now: Date())
        notifier?.show(alert, resolved: controller.state == "connected" || !controller.settings.desired)
    }

    private static func title(of action: UserAction) -> String {
        switch action {
        case .fullDiskAccess: return "Open Full Disk Access Settings…"
        case .messages: return "Open Messages"
        case .account: return "Account Settings…"
        }
    }

    @objc private func performAction() {
        switch controller.action {
        case .fullDiskAccess:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
        case .messages:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Messages.app"))
        case .account: settings()
        case nil: break
        }
    }

    /// A notification click does what the menu would offer first for the current state.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { [self] in
            if controller.action != nil { performAction() }
            else if controller.state == "code" { enterCode() }
            else { item.button?.performClick(nil) }
            completionHandler()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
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

    @objc private func toggle() { controller.needsDisconnect ? controller.disconnect() : controller.connect() }
    @objc private func retry() { controller.retryNow() }

    @objc private func enterCode() {
        let alert = NSAlert()
        alert.messageText = "Enter verification code"
        alert.informativeText = "Use the fresh six-digit code sent for this sign-in."
        let code = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 270, height: 26))
        alert.accessoryView = code
        alert.addButton(withTitle: "Submit")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            do { try controller.submitCode(code.stringValue); break }
            catch { show(error.localizedDescription) }
        }
        code.stringValue = ""
    }

    @objc private func settings() {
        let alert = NSAlert()
        alert.messageText = "KAIST account"
        alert.informativeText = "The password is saved in your login Keychain. Saving reconnects an active Auto KVPN connection. Never enter your Mac administrator password here."
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: 175)
        let username = NSTextField(string: controller.settings.username)
        username.placeholderString = "KAIST ID"
        let password = NSSecureTextField(string: "")
        password.placeholderString = "KAIST password"
        let realm = NSPopUpButton()
        realm.addItems(withTitles: ["KAIST Members", "Visitors", "Graduates"])
        realm.selectItem(withTitle: controller.settings.realm)
        for (title, field) in [("KAIST ID", username as NSView), ("Password", password as NSView), ("Realm", realm as NSView)] {
            stack.addArrangedSubview(NSTextField(labelWithString: title))
            stack.addArrangedSubview(field)
            field.widthAnchor.constraint(equalToConstant: 320).isActive = true
        }
        alert.accessoryView = stack
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        while alert.runModal() == .alertFirstButtonReturn {
            do {
                let name = username.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, !password.stringValue.isEmpty else { throw KVPNError.message("Enter both the KAIST ID and password.") }
                try savePassword(password.stringValue, username: name)
                try controller.updateAccount(username: name, realm: realm.titleOfSelectedItem ?? "KAIST Members")
                break
            } catch { show(error.localizedDescription) }
        }
        password.stringValue = ""
    }

    @objc private func events() {
        let alert = NSAlert()
        alert.messageText = "Recent Auto KVPN events"
        alert.informativeText = "Up to 100 events from this app session. Passwords, cookies and SMS codes are excluded."
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: scroll.bounds)
        text.isEditable = false
        text.isVerticallyResizable = true
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.string = controller.events.joined(separator: "\n")
        scroll.documentView = text
        alert.accessoryView = scroll
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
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
        if controller.state == "off" { NSApp.terminate(nil) }
        else if controller.state == "attention" {
            quitRequested = false
            let alert = NSAlert()
            alert.messageText = "Connection shutdown needs attention"
            alert.informativeText = controller.detail + " Quit anyway only if you accept that the tunnel may still be running."
            alert.addButton(withTitle: "Keep Open")
            alert.addButton(withTitle: "Quit Anyway")
            if alert.runModal() == .alertSecondButtonReturn { NSApp.terminate(nil) }
        }
    }

    private func show(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Auto KVPN"
        alert.informativeText = message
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
