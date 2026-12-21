// The saved account preferences, `preferences.json`: the KAIST ID, the realm, the saved Connect choice and the
// Automatic SMS setting, in a versioned format (`FormatVersions.accountPreferences`). The password is never here.
import Foundation

/// The saved account and Connect choice, as read from and written to `preferences.json`.
struct AccountSettings: Codable {
    var username = ""
    var realm = "KAIST Members"
    var desired = false
    /// Whether a sign-in reads the SMS code from Messages. Off: the person types every code, Messages is
    /// not read, and the readiness items that need Messages are off by choice.
    var automaticSMS = true
    // The delivery preference belongs to this Mac. Keep the previous SMS choice for the return trip.
    static let emailKey = "KVPNEmailDelivery"
    var emailDelivery = false
    var readsMessages: Bool { !emailDelivery && automaticSMS }
    var formatVersion = FormatVersions.accountPreferences
    /// A failed load is retained and prevents overwriting the original file. It is never serialized.
    var loadFailure: Problem?

    enum CodingKeys: String, CodingKey { case username, realm, desired, automaticSMS, formatVersion }

    init(username: String = "", realm: String = "KAIST Members") {
        self.username = username
        self.realm = realm
    }

    /// Reads formats 1, 2.0 and 2.1. Another major version is refused by name and never overwritten. Saving
    /// writes the current format, without format 1's attempt quota.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let stored = try values.decodeIfPresent(FormatVersion.self, forKey: .formatVersion) ?? FormatVersion(major: 1, minor: 0)
        guard stored.major == 1 || FormatVersions.accountPreferences.reads(stored) else {
            throw UnreadableFormat(found: stored)
        }
        username = try values.decode(String.self, forKey: .username)
        realm = try values.decode(String.self, forKey: .realm)
        desired = try values.decode(Bool.self, forKey: .desired)
        automaticSMS = try values.decodeIfPresent(Bool.self, forKey: .automaticSMS) ?? true
    }

    /// Preferences of a major format version this app does not read.
    struct UnreadableFormat: Error {
        let found: FormatVersion
    }

    static let directory = NSHomeDirectory() + "/Library/Application Support/auto-kvpn"
    static let path = directory + "/preferences.json"

    static func load(from location: URL = URL(fileURLWithPath: path)) -> AccountSettings {
        do {
            let data = try Data(contentsOf: location)
            return try JSONDecoder().decode(AccountSettings.self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return AccountSettings()
        } catch let error as UnreadableFormat {
            var settings = AccountSettings()
            settings.loadFailure = .settingsUnreadable(path: location.path, format: error.found)
            return settings
        } catch {
            var settings = AccountSettings()
            settings.loadFailure = .settingsUnreadable(path: location.path, format: nil)
            return settings
        }
    }

    func save(to location: URL = URL(fileURLWithPath: path)) throws {
        if let loadFailure { throw KVPNError.message(loadFailure.sentence) }
        try FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(self)
        try data.write(to: location, options: .atomic)
        chmod(location.path, 0o600)
    }
}
