// The saved account preferences, `preferences.json`: the KAIST ID, the realm, the saved Connect choice and how
// the verification code arrives, in a versioned format (`FormatVersions.accountPreferences`). The password is
// never here.
import Foundation

/// The saved account and Connect choice, as read from and written to `preferences.json`.
struct AccountSettings: Codable {
    var username = ""
    var realm = "KAIST Members"
    var desired = false
    /// How each sign-in's verification code arrives. It applies from the next sign-in.
    var codeDelivery = CodeDelivery.automaticSMS
    var formatVersion = FormatVersions.accountPreferences
    /// A failed load is retained and prevents overwriting the original file. It is never serialized.
    var loadFailure: Problem?

    enum CodingKeys: String, CodingKey {
        case username, realm, desired, codeDelivery, formatVersion
        /// Format 2.1's switch, read and never written: off was the typed SMS code.
        case automaticSMS
    }

    init(username: String = "", realm: String = "KAIST Members") {
        self.username = username
        self.realm = realm
    }

    /// Reads formats 1, 2.0, 2.1 and 2.2. Another major version is refused by name and never overwritten. Saving
    /// writes the current format, without format 1's attempt quota and 2.1's Automatic SMS switch.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let stored = try values.decodeIfPresent(FormatVersion.self, forKey: .formatVersion) ?? FormatVersion(major: 1, minor: 0)
        guard stored.major == 1 || FormatVersions.accountPreferences.reads(stored) else {
            throw UnreadableFormat(found: stored)
        }
        username = try values.decode(String.self, forKey: .username)
        realm = try values.decode(String.self, forKey: .realm)
        desired = try values.decode(Bool.self, forKey: .desired)
        if let delivery = try values.decodeIfPresent(CodeDelivery.self, forKey: .codeDelivery) {
            codeDelivery = delivery
        } else {
            codeDelivery = try values.decodeIfPresent(Bool.self, forKey: .automaticSMS) ?? true ? .automaticSMS : .typedSMS
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(username, forKey: .username)
        try values.encode(realm, forKey: .realm)
        try values.encode(desired, forKey: .desired)
        try values.encode(codeDelivery, forKey: .codeDelivery)
        try values.encode(formatVersion, forKey: .formatVersion)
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
