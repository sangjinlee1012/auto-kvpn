// Where the app shows itself: each Show Auto KVPN in choice, its persistence, and what changing it does.
import AppKit
import Testing
@testable import KVPNCore

struct AppPresenceTests {
    /// Each choice gives its activation policy, menu bar shield and window, and none hides both. The choice
    /// persists, an unknown stored value reads as Menu Bar, and changing it opens or closes the window at once.
    /// Checks STA-10 and STA-4.
    @Test func eachChoiceGivesItsPolicyShieldAndWindowAndPersists() throws {
        #expect(AppPresence.allCases.map(\.title) == ["Menu Bar", "Dock and Window", "Both"])
        #expect(AppPresence.allCases.map(\.activationPolicy) == [.accessory, .regular, .regular])
        #expect(AppPresence.allCases.map(\.showsStatusItem) == [true, false, true])
        #expect(AppPresence.allCases.map(\.showsDock) == [false, true, true])
        #expect(AppPresence.allCases.allSatisfy { $0.showsStatusItem || $0.showsDock })
        #expect(AppPresence.allCases.map(\.statusSurface) == [.panel, .window, .window])

        #expect(AppPresence.dockAndWindow.windowChange(from: .menuBar) == .show)
        #expect(AppPresence.both.windowChange(from: .menuBar) == .show)
        #expect(AppPresence.menuBar.windowChange(from: .both) == .close)
        #expect(AppPresence.menuBar.windowChange(from: .dockAndWindow) == .close)
        #expect(AppPresence.both.windowChange(from: .dockAndWindow) == .keep)
        #expect(AppPresence.menuBar.windowChange(from: .menuBar) == .keep)

        let name = "AutoKVPN.AppPresenceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(DisplayPreferences(defaults: defaults).presence == .menuBar)
        DisplayPreferences(defaults: defaults).presence = .dockAndWindow
        #expect(DisplayPreferences(defaults: defaults).presence == .dockAndWindow)
        // A value of a later version is read as the default and left in place until the person chooses.
        defaults.set("tray", forKey: "presence")
        #expect(DisplayPreferences(defaults: defaults).presence == .menuBar)
        #expect(defaults.string(forKey: "presence") == "tray")
    }
}
