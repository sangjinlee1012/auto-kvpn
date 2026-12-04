// Presentation-only preferences. They never change connection management or network probing.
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

enum MenuBarIconStyle: String, CaseIterable, Identifiable {
    case color = "Color"
    case monochrome = "Monochrome"

    var id: Self { self }
}

final class DisplayPreferences: ObservableObject {
    @Published var refreshInterval: DisplayRefreshInterval {
        didSet { defaults.set(refreshInterval.rawValue, forKey: Self.refreshKey) }
    }
    @Published var iconStyle: MenuBarIconStyle {
        didSet { defaults.set(iconStyle.rawValue, forKey: Self.iconKey) }
    }
    private let defaults: UserDefaults
    private static let refreshKey = "statisticsRefreshSeconds"
    private static let iconKey = "menuBarIconStyle"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refreshInterval = DisplayRefreshInterval(rawValue: defaults.integer(forKey: Self.refreshKey)) ?? .fiveSeconds
        iconStyle = defaults.string(forKey: Self.iconKey).flatMap(MenuBarIconStyle.init(rawValue:)) ?? .color
    }
}
