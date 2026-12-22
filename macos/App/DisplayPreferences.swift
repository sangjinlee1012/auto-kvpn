// Presentation-only preferences: where the app shows itself, its appearance, the icon's colors and symbols and the
// statistics refresh. They are kept in the app's user defaults, never change connection management or network probing, and
// carry no format version: a value this app does not know reads as the default and is not overwritten until the
// person chooses.
import AppKit
import Combine
import Foundation

/// How often the visible status panel or window copies the latest readings, in seconds.
enum DisplayRefreshInterval: Int, CaseIterable, Identifiable {
    case twoSeconds = 2
    case fiveSeconds = 5
    case tenSeconds = 10
    case thirtySeconds = 30

    var id: Self { self }
    var title: String { "Every \(rawValue) seconds" }
}

/// The colors of the menu bar icon and the Dock icon's badge. Stored by its raw value.
enum StatusIconStyle: String, CaseIterable, Identifiable {
    case color = "Color"
    case monochrome = "Monochrome"

    var id: Self { self }
}

/// Light or dark for Auto KVPN's windows, status panel and alerts, or the system's choice. Stored by its
/// raw value. The menu bar icon and the Dock badge do not follow it (see Palette).
enum AppearanceChoice: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: Self { self }

    /// The appearance to set on the app and the panel. Nil follows macOS.
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// The display preferences, read from and written to `defaults` as each changes.
final class DisplayPreferences: ObservableObject {
    @Published var refreshInterval: DisplayRefreshInterval {
        didSet { defaults.set(refreshInterval.rawValue, forKey: Self.refreshKey) }
    }
    @Published var iconStyle: StatusIconStyle {
        didSet { defaults.set(iconStyle.rawValue, forKey: Self.iconKey) }
    }
    @Published var connectionSign: ConnectionSign {
        didSet { defaults.set(connectionSign.rawValue, forKey: Self.signKey) }
    }
    @Published var appearance: AppearanceChoice {
        didSet { defaults.set(appearance.rawValue, forKey: Self.appearanceKey) }
    }
    /// Show Auto KVPN in: the menu bar, the Dock and the window, or both.
    @Published var presence: AppPresence {
        didSet { defaults.set(presence.rawValue, forKey: Self.presenceKey) }
    }
    private let defaults: UserDefaults
    private static let refreshKey = "statisticsRefreshSeconds"
    private static let iconKey = "menuBarIconStyle"
    private static let signKey = "connectionSymbol"
    private static let presenceKey = "presence"
    private static let appearanceKey = "appearance"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refreshInterval = DisplayRefreshInterval(rawValue: defaults.integer(forKey: Self.refreshKey)) ?? .fiveSeconds
        iconStyle = defaults.string(forKey: Self.iconKey).flatMap(StatusIconStyle.init(rawValue:)) ?? .color
        connectionSign = defaults.string(forKey: Self.signKey).flatMap(ConnectionSign.init(rawValue:)) ?? .chainAndPower
        presence = defaults.string(forKey: Self.presenceKey).flatMap(AppPresence.init(rawValue:)) ?? .menuBar
        appearance = defaults.string(forKey: Self.appearanceKey).flatMap(AppearanceChoice.init(rawValue:)) ?? .system
    }
}
