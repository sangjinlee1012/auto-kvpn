// Persistent intent must survive upgrades. Malformed or newer settings are never silently overwritten.
import Foundation
import Testing
@testable import KVPNCore

struct SettingsTests {
    /// Checks STA-2.
    @Test func displayRefreshDefaultsAndPersistsWithoutChangingAccountSettings() {
        let name = "AutoKVPN.DisplayTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = DisplayPreferences(defaults: defaults)
        #expect(preferences.refreshInterval == .fiveSeconds)
        preferences.refreshInterval = .tenSeconds
        #expect(DisplayPreferences(defaults: defaults).refreshInterval == .tenSeconds)
        defaults.set(-10, forKey: "statisticsRefreshSeconds")
        #expect(DisplayPreferences(defaults: defaults).refreshInterval == .fiveSeconds)
    }

    /// Checks PRG-1.
    @Test func existingSettingsKeepAccountAndIntentWhenUpgraded() throws {
        let data = Data(#"{"username":"example","realm":"KAIST Members","desired":true,"signIns":[10,20,30]}"#.utf8)
        let settings = try JSONDecoder().decode(AccountSettings.self, from: data)
        #expect(settings.username == "example")
        #expect(settings.desired)
        let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as! [String: Any]
        #expect(saved["formatVersion"] as? Int == 2)
        #expect(saved["desired"] as? Bool == true)
    }

    @Test func damagedAndFutureSettingsRemainUntouched() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("preferences.json")
        #expect(AccountSettings.load(from: file).loadFailure == nil)
        for text in ["broken", #"{"formatVersion":999,"username":"example","realm":"KAIST Members","desired":true,"signIns":[]}"#] {
            let original = Data(text.utf8)
            try original.write(to: file)
            let settings = AccountSettings.load(from: file)
            #expect(settings.loadFailure != nil)
            #expect(!settings.desired)
            #expect(throws: (any Error).self) { try settings.save(to: file) }
            #expect(try Data(contentsOf: file) == original)
        }
    }

    /// Checks PRG-1.
    @Test func savingAndLoadingRetainAnExplicitStop() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("preferences.json")
        var settings = AccountSettings(username: "example")
        settings.desired = true
        try settings.save(to: file)
        settings.desired = false
        try settings.save(to: file)
        let loaded = AccountSettings.load(from: file)
        #expect(loaded.username == "example")
        #expect(!loaded.desired)
        #expect(loaded.loadFailure == nil)
    }
}
