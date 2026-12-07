// The one owner of every format version that outlives one run of a program: what the app, the helper and
// the command write for each other or for a later run. A format change edits its value here, and its reader
// refuses another major version by name.
import Foundation

/// The version of each lasting format.
enum FormatVersions {
    /// The JSON lines between the app, the command's helper requests and the root helper.
    static let helperProtocol = FormatVersion(major: 2, minor: 0)

    /// `preferences.json`: the account name, realm, saved Connect choice and Automatic SMS setting
    /// (`AccountSettings`). Formats 1 and 2.0, which stored an integer and had no Automatic SMS field, are still
    /// read. 2.1 added that optional field.
    static let accountPreferences = FormatVersion(major: 2, minor: 1)

    /// `activity.sqlite3`, as SQLite's `user_version`: the saved problems and renewals with their evidence.
    /// Versions 0 to 4 are upgraded in place. Version 5 added each row's reply to its sign-in's code request.
    static let activityDatabase = 5

    /// The report of `auto-kvpn status --json` (`StatusReport`), which agents and scripts read.
    static let statusReport = FormatVersion(major: 1, minor: 0)

    // The session hand-over file (`SessionHandoff`) carries no version. Its keys are checked exactly, and its
    // format must stay as the 0.3.17 helper writes it.
}

/// A `major.minor` format version. A reader accepts its own major version with any minor version, and refuses
/// another major version by name (INS-2). A minor version adds optional fields only.
struct FormatVersion: Codable, Equatable, CustomStringConvertible {
    let major: Int
    let minor: Int

    init(major: Int, minor: Int) {
        self.major = major
        self.minor = minor
    }

    var description: String { "\(major).\(minor)" }

    /// Whether a reader of this version understands a message of `other`.
    func reads(_ other: FormatVersion) -> Bool { other.major == major }

    /// Encodes as the string "2.0". Decodes "2.0", and decodes a bare integer, which only a 0.3 helper sends,
    /// as that major version, so 0.3's protocol 1 is refused as "1.0".
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let major = try? container.decode(Int.self) {
            self.init(major: major, minor: 0)
            return
        }
        let text = try container.decode(String.self)
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let major = Int(parts[0]), let minor = Int(parts[1]), major >= 0, minor >= 0 else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "A format version is major.minor.")
        }
        self.init(major: major, minor: minor)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}
