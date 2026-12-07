// Presentation-only preferences: where the app shows itself, the icon style and the statistics refresh. They are
// kept in the app's user defaults, never change connection management or network probing, and carry no format
// version: a value this app does not know reads as the default and is not overwritten until the person chooses.
import Combine
import Foundation

enum DisplayRefreshInterval: Int, CaseIterable, Identifiable {
    case twoSeconds = 2
    case fiveSeconds = 5
    case tenSeconds = 10
    case thirtySeconds = 30

    var id: Self { self }
    var title: String { "Every \(rawValue) seconds" }
}

/// The colors of the menu bar shield and the Dock icon's badge (STA-1). Stored by its raw value.
enum StatusIconStyle: String, CaseIterable, Identifiable {
    case color = "Color"
    case monochrome = "Monochrome"

    var id: Self { self }
}

final class DisplayPreferences: ObservableObject {
    @Published var refreshInterval: DisplayRefreshInterval {
        didSet { defaults.set(refreshInterval.rawValue, forKey: Self.refreshKey) }
    }
    @Published var iconStyle: StatusIconStyle {
        didSet { defaults.set(iconStyle.rawValue, forKey: Self.iconKey) }
    }
    /// Show Auto KVPN in: the menu bar, the Dock and the window, or both (STA-10).
    @Published var presence: AppPresence {
        didSet { defaults.set(presence.rawValue, forKey: Self.presenceKey) }
    }
    private let defaults: UserDefaults
    private static let refreshKey = "statisticsRefreshSeconds"
    private static let iconKey = "menuBarIconStyle"
    private static let presenceKey = "presence"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refreshInterval = DisplayRefreshInterval(rawValue: defaults.integer(forKey: Self.refreshKey)) ?? .fiveSeconds
        iconStyle = defaults.string(forKey: Self.iconKey).flatMap(StatusIconStyle.init(rawValue:)) ?? .color
        presence = defaults.string(forKey: Self.presenceKey).flatMap(AppPresence.init(rawValue:)) ?? .menuBar
    }
}
