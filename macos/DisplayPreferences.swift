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

final class DisplayPreferences: ObservableObject {
    @Published var refreshInterval: DisplayRefreshInterval {
        didSet { defaults.set(refreshInterval.rawValue, forKey: Self.refreshKey) }
    }
    private let defaults: UserDefaults
    private static let refreshKey = "statisticsRefreshSeconds"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refreshInterval = DisplayRefreshInterval(rawValue: defaults.integer(forKey: Self.refreshKey)) ?? .fiveSeconds
    }
}
