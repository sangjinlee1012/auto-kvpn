// Where Auto KVPN shows itself: the menu bar, the Dock with the status window, or both (STA-10). `AppPresence` is
// the person's choice, and its decisions are pure functions of it. `PresenceApplier` is the thin layer that
// applies them to AppKit: the activation policy, the status item and the Dock icon.
import AppKit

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
