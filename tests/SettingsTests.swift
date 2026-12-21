// Persistent intent must survive upgrades. Malformed or newer settings are never silently overwritten.
import AppKit
import Foundation
import Testing
@testable import KVPNCore

struct SettingsTests {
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

    /// System by default, each choice kept, an unknown value read as System and left as written, and each
    /// choice's appearance.
    @Test func appearanceDefaultsToSystemAndPersists() {
        let name = "AutoKVPN.AppearanceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(DisplayPreferences(defaults: defaults).appearance == .system)
        for choice in [AppearanceChoice.light, .dark, .system] {
            DisplayPreferences(defaults: defaults).appearance = choice
            #expect(DisplayPreferences(defaults: defaults).appearance == choice)
        }
        defaults.set("Sepia", forKey: "appearance")
        #expect(DisplayPreferences(defaults: defaults).appearance == .system)
        #expect(defaults.string(forKey: "appearance") == "Sepia")
        #expect(AppearanceChoice.system.appearance == nil)
        #expect(AppearanceChoice.light.appearance?.name == .aqua)
        #expect(AppearanceChoice.dark.appearance?.name == .darkAqua)
    }

    /// Formats 1 and 2.0 are read as the automatic SMS code, 2.1's switch off as the typed SMS code, 2.2 keeps its
    /// choice, and saving writes 2.2 without the switch.
    @Test func existingSettingsKeepAccountAndIntentWhenUpgraded() throws {
        let formats = [#"{"username":"example","realm":"KAIST Members","desired":true,"signIns":[10,20,30]}"#,
                       #"{"formatVersion":2,"username":"example","realm":"KAIST Members","desired":true}"#,
                       #"{"formatVersion":"2.1","username":"example","realm":"KAIST Members","desired":true,"automaticSMS":true}"#,
                       #"{"formatVersion":"2.1","username":"example","realm":"KAIST Members","desired":true,"automaticSMS":false}"#,
                       #"{"formatVersion":"2.2","username":"example","realm":"KAIST Members","desired":true,"codeDelivery":"typed-email"}"#]
        let deliveries: [CodeDelivery] = [.automaticSMS, .automaticSMS, .automaticSMS, .typedSMS, .typedEmail]
        for (index, text) in formats.enumerated() {
            let settings = try JSONDecoder().decode(AccountSettings.self, from: Data(text.utf8))
            #expect(settings.username == "example")
            #expect(settings.desired)
            #expect(settings.codeDelivery == deliveries[index])
            let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as! [String: Any]
            #expect(saved["formatVersion"] as? String == "2.2")
            #expect(saved["desired"] as? Bool == true)
            #expect(saved["codeDelivery"] as? String == deliveries[index].rawValue)
            #expect(saved["automaticSMS"] == nil)
            #expect(saved["signIns"] == nil)
        }
    }

    @Test func damagedAndFutureSettingsRemainUntouched() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("preferences.json")
        #expect(AccountSettings.load(from: file).loadFailure == nil)
        let cases: [(String, FormatVersion?)] = [
            ("broken", nil),
            (#"{"formatVersion":"2.x","username":"example","realm":"KAIST Members","desired":true}"#, nil),
            (#"{"formatVersion":999,"username":"example","realm":"KAIST Members","desired":true,"signIns":[]}"#,
             FormatVersion(major: 999, minor: 0)),
            (#"{"formatVersion":"3.0","username":"example","realm":"KAIST Members","desired":true}"#,
             FormatVersion(major: 3, minor: 0)),
        ]
        for (text, format) in cases {
            let original = Data(text.utf8)
            try original.write(to: file)
            let settings = AccountSettings.load(from: file)
            #expect(settings.loadFailure == .settingsUnreadable(path: file.path, format: format))
            // Another major version is refused by name.
            if let format { #expect(settings.loadFailure?.sentence.contains("format \(format)") == true) }
            #expect(!settings.desired)
            #expect(throws: (any Error).self) { try settings.save(to: file) }
            #expect(try Data(contentsOf: file) == original)
        }
    }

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
