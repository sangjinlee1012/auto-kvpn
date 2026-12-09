// Where Auto KVPN shows itself: the menu bar, the Dock with the status window, or both (STA-10). `AppPresence` is
// the person's choice, and its decisions are pure functions of it. `PresenceApplier` is the thin layer that
// applies them to AppKit: the activation policy, the status item and the Dock icon.
import AppKit
import Darwin

/// The **Show Auto KVPN in** choice. There is no choice with neither, so the app is always reachable.
enum AppPresence: String, CaseIterable, Identifiable {
    /// A shield in the menu bar that opens the status panel. No Dock icon. The default.
    case menuBar
    /// A Dock icon and the status window, without the menu bar shield.
    case dockAndWindow
    /// The menu bar shield and its panel, and the Dock icon and the window.
    case both

    /// Stored in the display preferences by its raw value, which never changes with the label.
    var id: Self { self }

    var title: String {
        switch self {
        case .menuBar: return "Menu Bar"
        case .dockAndWindow: return "Dock and Window"
        case .both: return "Both"
        }
    }

    /// Whether the menu bar shows the shield.
    var showsStatusItem: Bool { self != .dockAndWindow }

    /// Whether the Dock shows the app. The status window belongs to the Dock icon: it is the window the Dock
    /// icon opens, so it is offered exactly when the Dock icon is.
    var showsDock: Bool { self != .menuBar }

    /// An app in the Dock is a regular app, with a main menu and ⌘-Tab. Without it, an accessory.
    var activationPolicy: NSApplication.ActivationPolicy { showsDock ? .regular : .accessory }

    /// What happens to the status window when the person changes the choice from `old` to this one: it opens
    /// with the Dock icon and closes with it, so choosing **Dock and Window** shows the window at once.
    func windowChange(from old: AppPresence) -> WindowChange {
        guard old.showsDock != showsDock else { return .keep }
        return showsDock ? .show : .close
    }

    enum WindowChange: Equatable {
        case show
        case close
        case keep
    }

    /// Where a notification click shows the current status (STA-4): the window when the app has one, otherwise
    /// the panel at the menu bar shield.
    var statusSurface: StatusSurface { showsDock ? .window : .panel }

    /// Whether the window opens once the first check round has answered after a launch (STA-13). A launch the
    /// person asked for, from Finder or Spotlight, shows it. A login launch, and launchd's restart after an
    /// exit nobody chose, show it only when action is required or Setup has a problem, so a connection that
    /// simply comes up shows only the Dock icon.
    func showsWindowAtLaunch(openedByPerson: Bool, connection: Connection, readiness: Readiness) -> Bool {
        guard showsDock else { return false }
        return openedByPerson || connection == .actionRequired || !readiness.problems.isEmpty
    }

    // MARK: Closing, reopening and quitting (STA-12)

    /// What a click on the Dock icon, or opening the app from Finder or Spotlight while it runs, shows: the
    /// window when the app has one. Without one, Setup while Connect is blocked, otherwise the panel.
    func reopenShows(connectBlocked: Bool) -> Reopen {
        if showsDock { return .window }
        return connectBlocked ? .setup : .panel
    }

    enum Reopen: Equatable {
        case window
        case panel
        case setup
    }

    /// Whether a request to terminate from outside the app quits at once or asks first. Quit and Disconnect
    /// has already chosen, and logout, restart and shutdown must not wait on a dialog. A Quit from the Dock asks,
    /// because in a Dock app it is a habit and quitting disconnects (PRG-1). Without a Dock icon, the request
    /// comes from macOS, such as the Quit & Reopen that System Settings sends, and launchd starts the app again.
    func termination(quitChosen: Bool, systemEnding: Bool) -> Termination {
        quitChosen || systemEnding || !showsDock ? .terminate : .ask
    }

    enum Termination: Equatable {
        case terminate
        case ask
    }

    /// The question that ⌘Q and the Dock's Quit ask. Its second button quits and disconnects.
    static func quitConfirmation() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Quit Auto KVPN and disconnect KVPN?"
        alert.informativeText = "Auto KVPN keeps KVPN connected only while it runs. To keep the connection, close the window instead."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Quit and Disconnect")
        return alert
    }
}

/// One item of the Dock icon's menu (STA-12). A control is enabled only from `Display.actions`, as in the status
/// view, and carries what the menu showed, so it acts only on that (STA-3).
struct DockMenuItem: Equatable {
    let title: String
    /// Nil when the item cannot act now, which disables it.
    let command: StatusCommand?

    /// The end control the status offers, named as there, or else Connect, then Renew Session… and Settings….
    /// Connect needs the readiness the status view's Connect needs.
    static func items(_ display: Display, readiness: Readiness?) -> [DockMenuItem] {
        let request: DockMenuItem
        if let end = display.end {
            request = DockMenuItem(title: end.title, command: .act(.end(end)))
        } else {
            let ready = display.offersConnect(ready: readiness?.readyToConnect ?? true)
            request = DockMenuItem(title: "Connect", command: ready ? .act(.connect) : nil)
        }
        return [request,
                DockMenuItem(title: "Renew Session…", command: display.renewableSession.map { .act(.renewSession($0)) }),
                DockMenuItem(title: "Settings…", command: .settings)]
    }
}

/// A copy opened from Finder or Spotlight hands over to launchd, which starts the app as at login. This empty,
/// user-owned directory tells the started app that the person opened it, so it shows its window (STA-13).
enum OpenRequest {
    static func mark(in directory: String = AccountSettings.directory) {
        mkdir(directory + "/open-requested", 0o700)
    }

    /// Whether the person opened the app, once: the mark is removed as it is read.
    static func consume(in directory: String = AccountSettings.directory) -> Bool {
        rmdir(directory + "/open-requested") == 0
    }
}

/// What a copy that launchd did not start does after it asks launchd to start the login item, which then runs
/// as the one managed copy (`MenuApp.handOverToLaunchd`).
enum LaunchdHandOver: Equatable {
    /// launchd started the login item, or another copy serves: this copy leaves.
    case leave
    /// No login item is installed, as for a build run from its folder: this copy runs by itself.
    case noLoginItem
    /// launchd could neither start nor load the login item, and no other copy serves: this copy runs by itself,
    /// and launchd will not restart it after a crash or Quit & Reopen. `answers` says what each launchctl call
    /// answered.
    case refused(answers: [String])

    /// Output of a launchctl answer kept in the diagnostic messages, in bytes of UTF-8: its first line, which
    /// names launchd's reason, such as "Bootstrap failed: 5: Input/output error".
    static let answerLimit = 200

    /// Starts the login item `label` in `domain`, loading it from `plist` first if it is not loaded. `launchctl`
    /// runs launchctl with arguments and returns its exit status and output. `takeLock` takes the app's single
    /// instance lock and returns false when another copy holds it.
    static func ask(domain: String, label: String, plist: String,
                    launchctl: ([String]) throws -> (Int32, String), takeLock: () throws -> Bool) throws -> LaunchdHandOver {
        var answers: [String] = []
        for arguments in [["kickstart", "\(domain)/\(label)"], ["bootstrap", domain, plist]] {
            do {
                let (status, output) = try launchctl(arguments)
                if status == 0 { return .leave }
                let line = output.split(separator: "\n").first.map { String(decoding: $0.utf8.prefix(answerLimit), as: UTF8.self) } ?? ""
                answers.append("launchctl \(arguments[0]) exited with status \(status)" + (line.isEmpty ? "" : ": \(line)"))
            } catch {
                answers.append("launchctl \(arguments[0]) could not run: \(error.localizedDescription)")
            }
        }
        return try takeLock() ? .refused(answers: answers) : .leave
    }

    /// The diagnostic message of a refused hand-over, nil otherwise.
    var diagnostic: String? {
        guard case .refused(let answers) = self else { return nil }
        return "launchd did not start the login item, so this copy runs by itself, and launchd will not restart it "
            + "after a crash or Quit & Reopen. " + answers.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
    }
}

/// The two places the one status view is shown (STA-11).
enum StatusSurface: Equatable {
    case panel
    case window
}

/// Applies an `AppPresence` to AppKit. Holds no decision of its own.
final class PresenceApplier {
    private let item: NSStatusItem
    /// The app's own icon, under the state badge of the Dock icon.
    private let baseIcon: NSImage?
    private(set) var presence: AppPresence?

    init(item: NSStatusItem, baseIcon: NSImage? = NSApp.applicationIconImage) {
        self.item = item
        self.baseIcon = baseIcon.flatMap { $0.copy() as? NSImage }
    }

    /// Sets the activation policy and the shield's visibility. Returns what the status window must do, which
    /// the caller carries out because it owns the window.
    @discardableResult
    func apply(_ presence: AppPresence) -> AppPresence.WindowChange {
        let change = self.presence.map { presence.windowChange(from: $0) } ?? .keep
        self.presence = presence
        item.isVisible = presence.showsStatusItem
        if NSApp.activationPolicy() != presence.activationPolicy {
            NSApp.setActivationPolicy(presence.activationPolicy)
            // Leaving the Dock deactivates the app, which would send Settings, where the choice was made, behind.
            NSApp.activate(ignoringOtherApps: true)
        }
        return change
    }

    /// The state in the menu bar shield and, while the app is in the Dock, on the Dock icon (STA-1).
    func show(_ shield: ShieldStatus, detail: String, style: StatusIconStyle) {
        item.button?.image = shield.menuBarImage(style: style)
        item.button?.toolTip = "\(shield.label). \(detail)"
        item.button?.setAccessibilityLabel(shield.label)
        if presence?.showsDock == true, let baseIcon {
            NSApp.applicationIconImage = shield.dockImage(base: baseIcon, style: style)
        }
    }
}
