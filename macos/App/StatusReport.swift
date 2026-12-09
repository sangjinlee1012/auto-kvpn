// The report of `auto-kvpn status --json`: one declared, versioned format that agents and scripts read (CLI-2).
// Built from `Display`, the helper's status and `Statistics`. It never holds a password, cookie or code (PRG-5).
import Foundation

/// The machine-readable state. Every field has a fixed name and a base unit: seconds, milliseconds, bytes, and
/// ISO 8601 times in UTC. A reader refuses another major `format` by name.
struct StatusReport: Codable, Equatable {
    /// The report's own version, `FormatVersions.statusReport`.
    var format: FormatVersion
    /// The running app's version.
    var version: String
    /// Whether the connection is requested.
    var requested: Bool
    var connection: Connection
    /// Who moves the connection forward (`Mover`): `settled`, `app`, `app-or-person` or `person`. Added in format
    /// 1.1, so a reader of 1.0 reports finds none.
    var mover: String?
    var build: Build
    /// The sentence the panel shows.
    var message: String
    /// The fix the panel offers, or null.
    var fix: String?
    /// Until when a code can be entered or a consent given, or null (SGN-6, SGN-7).
    var deadline: Date?
    /// Each link of the path to KAIST: `ok`, `broken` or `unknown`.
    var path: [String: String]
    /// Empty unless connected.
    var tunnel: Tunnel
    var statistics: Measured

    struct Build: Codable, Equatable {
        var app: String
        var helper: String
        var openconnect: String
    }

    struct Tunnel: Codable, Equatable {
        var interface: String?
        var address: String?
        /// `split` or `full`.
        var routes: String?
        var connectedAt: Date?
        var renewsAt: Date?
        var sessionStartedAt: Date?

        enum CodingKeys: String, CodingKey {
            case interface, address, routes
            case connectedAt = "connected_at"
            case renewsAt = "renews_at"
            case sessionStartedAt = "session_started_at"
        }
    }

    struct Measured: Codable, Equatable {
        var interruptionsToday: Int
        var longestGapTodaySeconds: Int
        var monitoringSince: Date
        var automaticRecoveries: Int
        var recoveriesNeedingAttention: Int
        var expiryRenewals: Int
        var requestedRenewals: Int
        var lastRecovery: LastRecovery?
        var firstConnectedAt: Date?
        var lastRenewalAt: Date?
        var vpnCheck: Check
        var networkCheck: Check
        var kaistDelayMs: Double?
        var internetDelayMs: Double?
        var receivedBytes: UInt64?
        var sentBytes: UInt64?

        enum CodingKeys: String, CodingKey {
            case interruptionsToday = "interruptions_today"
            case longestGapTodaySeconds = "longest_gap_today_seconds"
            case monitoringSince = "monitoring_since"
            case automaticRecoveries = "automatic_recoveries"
            case recoveriesNeedingAttention = "recoveries_needing_attention"
            case expiryRenewals = "expiry_renewals"
            case requestedRenewals = "requested_renewals"
            case lastRecovery = "last_recovery"
            case firstConnectedAt = "first_connected_at"
            case lastRenewalAt = "last_renewal_at"
            case vpnCheck = "vpn_check"
            case networkCheck = "network_check"
            case kaistDelayMs = "kaist_delay_ms"
            case internetDelayMs = "internet_delay_ms"
            case receivedBytes = "received_bytes"
            case sentBytes = "sent_bytes"
        }
    }

    struct LastRecovery: Codable, Equatable {
        var completedAt: Date
        var seconds: Double
        var neededAttention: Bool

        enum CodingKeys: String, CodingKey {
            case completedAt = "completed_at"
            case seconds
            case neededAttention = "needed_attention"
        }
    }

    /// One routine probe over the last hour.
    struct Check: Codable, Equatable {
        var samplesLastHour: Int
        var answeredLastHour: Int
        var fresh: Bool
        var interpretation: String
        var checkedAt: Date?
        var medianMsLastHour: Double?

        enum CodingKeys: String, CodingKey {
            case samplesLastHour = "samples_last_hour"
            case answeredLastHour = "answered_last_hour"
            case fresh, interpretation
            case checkedAt = "checked_at"
            case medianMsLastHour = "median_ms_last_hour"
        }
    }

    enum CodingKeys: String, CodingKey {
        case format, version, requested, connection, mover, build, message, fix, deadline, path, tunnel, statistics
    }

    init(format: FormatVersion, version: String, requested: Bool, connection: Connection, mover: String?, build: Build,
         message: String, fix: String?, deadline: Date?, path: [String: String], tunnel: Tunnel, statistics: Measured) {
        self.format = format
        self.version = version
        self.requested = requested
        self.connection = connection
        self.mover = mover
        self.build = build
        self.message = message
        self.fix = fix
        self.deadline = deadline
        self.path = path
        self.tunnel = tunnel
        self.statistics = statistics
    }

    /// `fix` and `deadline` are always present, as null when there is none, so a reader can tell a value that is
    /// absent from a field that is missing.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(format, forKey: .format)
        try container.encode(version, forKey: .version)
        try container.encode(requested, forKey: .requested)
        try container.encode(connection, forKey: .connection)
        try container.encodeIfPresent(mover, forKey: .mover)
        try container.encode(build, forKey: .build)
        try container.encode(message, forKey: .message)
        try container.encode(fix, forKey: .fix)
        try container.encode(deadline, forKey: .deadline)
        try container.encode(path, forKey: .path)
        try container.encode(tunnel, forKey: .tunnel)
        try container.encode(statistics, forKey: .statistics)
    }

    /// The JSON the app's socket sends: sorted keys, ISO 8601 times.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> StatusReport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(StatusReport.self, from: data)
    }
}

extension StatusReport.Check {
    init(_ summary: ProbeSummary) {
        samplesLastHour = summary.samples.count
        answeredLastHour = summary.answered
        fresh = summary.isFresh
        interpretation = summary.interpretation
        checkedAt = summary.latest?.time
        medianMsLastHour = summary.median
    }
}

/// The app's reply to one command over its socket.
enum CommandReply: Equatable {
    case status(StatusReport)
    case activity([String])
    case error(String)

    /// One JSON object. A report that cannot be encoded becomes an error reply.
    func encoded() -> Data {
        switch self {
        case .status(let report):
            if let data = try? report.encoded() { return data }
            return CommandReply.error("The status could not be encoded.").encoded()
        case .activity(let lines):
            return (try? JSONSerialization.data(withJSONObject: ["activity": lines], options: [.sortedKeys])) ?? Data()
        case .error(let message):
            return (try? JSONSerialization.data(withJSONObject: ["error": message], options: [.sortedKeys])) ?? Data()
        }
    }
}
