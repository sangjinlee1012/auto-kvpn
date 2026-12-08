// Local, bounded Activity storage. SQLite access stays on one background queue.
import Combine
import Darwin
import Foundation
import SQLite3

/// Which entries Activity lists: all, problems or renewals. The raw value is the picker's label.
enum ActivityFilter: String, CaseIterable, Identifiable {
    case all = "All Events"
    case problems = "Problems"
    case renewals = "Renewals"

    var id: Self { self }

    /// Only fixed clauses owned by the app are used in queries.
    var condition: String {
        switch self {
        case .all: return ""
        case .problems: return " AND cause IS NOT NULL"
        case .renewals: return " AND cause IS NULL"
        }
    }
}

/// One page of Activity's entries, with the period's totals beside it.
struct ActivityPage {
    let entries: [ActivityEntry]
    let oldest: Date?
    let problems: Int
    let connectionCounts: ConnectionCounts
    let renewalAttempts: Int

    func count(_ filter: ActivityFilter) -> Int {
        switch filter {
        case .all: return problems + renewalAttempts
        case .problems: return problems
        case .renewals: return renewalAttempts
        }
    }
}

/// The status panel's last problems: still loading, read, or unreadable.
enum RecentProblems {
    case loading
    case available([ActivityEntry])
    case unavailable
}

/// Database state is queue confined. Published state is assigned and observed on the main thread.
final class ActivityStore: ObservableObject, @unchecked Sendable {
    static let pageSize = 30
    @Published private(set) var revision = 0
    @Published private(set) var writeFailed = false
    @Published private(set) var recentProblems = RecentProblems.loading

    private let queue = DispatchQueue(label: "local.auto-kvpn.activity", qos: .utility)
    private let path: String
    private var database: ActivityDatabase?

    init(path: String = AccountSettings.directory + "/activity.sqlite3") {
        self.path = path
    }

    func record(_ change: ActivityChange) {
        queue.async {
            do {
                let database = try self.openDatabase()
                let now = Date()
                try database.record(change, at: now)
                self.publishChange(recent: try? database.recentProblems(at: now))
            } catch {
                DispatchQueue.main.async { self.writeFailed = true }
            }
        }
    }

    /// The popover needs only three entries and does not read the database on display refreshes.
    func loadRecentProblems() {
        queue.async {
            let recent = try? self.openDatabase().recentProblems(at: Date())
            DispatchQueue.main.async { self.recentProblems = recent.map(RecentProblems.available) ?? .unavailable }
        }
    }

    func page(since: Date, filter: ActivityFilter, index: Int) async throws -> ActivityPage {
        try await withCheckedThrowingContinuation { reply in
            queue.async {
                reply.resume(with: Result {
                    try self.openDatabase().page(since: since, through: Date(), filter: filter, index: index)
                })
            }
        }
    }

    func clear() async throws {
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            queue.async {
                reply.resume(with: Result {
                    try self.openDatabase().clear()
                    self.publishChange(recent: [], cleared: true)
                })
            }
        }
    }

    private func openDatabase() throws -> ActivityDatabase {
        if let database { return database }
        let opened = try ActivityDatabase(path: path, now: Date())
        database = opened
        return opened
    }

    private func publishChange(recent: [ActivityEntry]?, cleared: Bool = false) {
        DispatchQueue.main.async {
            self.recentProblems = recent.map(RecentProblems.available) ?? .unavailable
            if cleared { self.writeFailed = false }
            self.revision += 1
        }
    }
}

/// Only the ActivityStore queue may use this connection. A record and its pruning commit together.
final class ActivityDatabase {
    static let retentionDays = 30
    static let retention = TimeInterval(retentionDays * 86400)
    static let limit = 1000
    /// Completed outcomes use verification time. Earlier records and unresolved events use their saved start.
    private static let eventTime = "COALESCE(completed, started)"
    private var handle: OpaquePointer?

    init(path: String, now: Date) throws {
        var opened: OpaquePointer?
        guard sqlite3_open_v2(path, &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
              let opened else {
            sqlite3_close(opened)
            throw Failure.database
        }
        handle = opened
        do {
            if path != ":memory:" && chmod(path, 0o600) != 0 { throw Failure.database }
            sqlite3_busy_timeout(handle, 150)
            try run("PRAGMA secure_delete = ON")
            // Each upgrade step below ends at the current version. A new version adds the step from the one before.
            let current = FormatVersions.activityDatabase
            guard let version = try pragmaNumber("user_version"), (0...current).contains(version) else { throw Failure.format }
            if path != ":memory:" { try configureFileStorage(version: version) }
            switch version {
            case 0:
                try transaction {
                    try run("""
                        CREATE TABLE activity (
                            id TEXT PRIMARY KEY NOT NULL,
                            started REAL NOT NULL,
                            cause TEXT,
                            outcome TEXT NOT NULL,
                            seconds REAL,
                            logout TEXT,
                            completed REAL,
                            renewal_evidence TEXT,
                            logout_code TEXT,
                            code_request TEXT
                        )
                        """)
                    try run("CREATE INDEX activity_started ON activity(started)")
                    try run("PRAGMA user_version = \(current)")
                }
            case 1...4:
                try transaction {
                    if version == 1 { try run("ALTER TABLE activity ADD COLUMN logout TEXT") }
                    if version < 3 { try run("ALTER TABLE activity ADD COLUMN completed REAL") }
                    if version < 4 {
                        try run("ALTER TABLE activity ADD COLUMN renewal_evidence TEXT")
                        try run("ALTER TABLE activity ADD COLUMN logout_code TEXT")
                    }
                    try run("ALTER TABLE activity ADD COLUMN code_request TEXT")
                    try run("PRAGMA user_version = \(current)")
                }
            case current: break
            default: throw Failure.format
            }
            try transaction {
                try run("UPDATE activity SET outcome = ? WHERE outcome = ?",
                        [.text(ActivityOutcome.unknown.rawValue), .text(ActivityOutcome.waiting.rawValue)])
                try run("UPDATE activity SET outcome = ? WHERE outcome = ?",
                        [.text(ActivityOutcome.unknownAfterAction.rawValue), .text(ActivityOutcome.renewalNeedsAction.rawValue)])
                try prune(at: now)
            }
        } catch {
            sqlite3_close(handle)
            handle = nil
            throw error
        }
    }

    deinit { sqlite3_close(handle) }

    /// A single writer needs no persistent WAL. Reclaim free pages when pruning or clearing.
    private func configureFileStorage(version: Int) throws {
        let journal = try query("PRAGMA journal_mode = DELETE") { string($0, at: 0) }.first ?? nil
        guard journal == "delete" else { throw Failure.database }
        let priorMode = try pragmaNumber("auto_vacuum")
        guard priorMode != 1 else { return }
        try run("PRAGMA auto_vacuum = FULL")
        // Existing tables require one SQLite rebuild outside the schema migration transaction.
        // If interrupted after the rebuild, the previous schema and rows remain readable.
        if priorMode == 0 && version > 0 { try run("VACUUM") }
        guard try pragmaNumber("auto_vacuum") == 1 else { throw Failure.database }
    }

    private func pragmaNumber(_ name: String) throws -> Int? {
        try query("PRAGMA \(name)") { Int(sqlite3_column_int($0, 0)) }.first
    }

    func record(_ change: ActivityChange, at now: Date) throws {
        try transaction {
            switch change {
            case .add(let entry):
                try run("""
                    INSERT INTO activity (id, started, cause, outcome, seconds, logout, completed, renewal_evidence, logout_code,
                                          code_request)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, [
                    .text(entry.id.uuidString), .number(entry.startedAt.timeIntervalSince1970),
                    entry.cause.map { .text($0.rawValue) } ?? .null, .text(entry.outcome.rawValue),
                    entry.recoverySeconds.map(Value.number) ?? .null,
                    entry.logout.map { .text($0.outcome.rawValue) } ?? .null,
                    entry.completedAt.map { .number($0.timeIntervalSince1970) } ?? .null,
                    try encoded(entry.renewalEvidence), try encoded(entry.logout?.code), try encoded(entry.codeRequest)
                ])
            case .finish(let id, let outcome, let seconds, let completedAt):
                // An entry removed by retention or Clear Activity stays removed.
                try run("UPDATE activity SET outcome = ?, seconds = ?, completed = ? WHERE id = ? AND outcome IN (?, ?)",
                        [.text(outcome.rawValue), seconds.map(Value.number) ?? .null,
                         completedAt.map { .number($0.timeIntervalSince1970) } ?? .null, .text(id.uuidString),
                         .text(ActivityOutcome.waiting.rawValue), .text(ActivityOutcome.renewalNeedsAction.rawValue)])
            case .logout(let id, let result):
                try run("UPDATE activity SET logout = ?, logout_code = ? WHERE id = ? AND cause IS NULL",
                        [.text(result.outcome.rawValue), try encoded(result.code), .text(id.uuidString)])
            case .renewalNeedsAction(let id):
                try run("UPDATE activity SET outcome = ? WHERE id = ? AND cause IS NULL AND outcome = ?",
                        [.text(ActivityOutcome.renewalNeedsAction.rawValue), .text(id.uuidString),
                         .text(ActivityOutcome.waiting.rawValue)])
            case .renewalEvidence(let id, let evidence):
                try run("UPDATE activity SET renewal_evidence = ? WHERE id = ? AND cause IS NULL",
                        [try encoded(evidence), .text(id.uuidString)])
            case .codeRequest(let id, let reply):
                try run("UPDATE activity SET code_request = ? WHERE id = ?", [try encoded(reply), .text(id.uuidString)])
            }
            try prune(at: now)
        }
    }

    func recentProblems(at now: Date) throws -> [ActivityEntry] {
        try entries(from: now.addingTimeInterval(-Self.retention), through: now, filter: .problems, limit: 3, offset: 0,
                    timestamp: "started")
    }

    func page(since: Date, through now: Date, filter: ActivityFilter, index: Int) throws -> ActivityPage {
        try prune(at: now)
        let range: [Value] = [.number(since.timeIntervalSince1970), .number(now.timeIntervalSince1970)]
        let oldest = try query("SELECT MIN(\(Self.eventTime)) FROM activity") { date($0, at: 0) }.first ?? nil
        let totals = try query("""
            SELECT COUNT(cause),
                   COUNT(CASE WHEN outcome = ? THEN 1 END),
                   COUNT(CASE WHEN outcome = ? THEN 1 END),
                   COUNT(CASE WHEN outcome IN (?, ?) THEN 1 END),
                   COUNT(*) - COUNT(cause)
              FROM activity WHERE \(Self.eventTime) > ? AND \(Self.eventTime) <= ?
            """, [.text(ActivityOutcome.automaticRecovery.rawValue), .text(ActivityOutcome.recoveryAfterAction.rawValue),
                   .text(ActivityOutcome.renewed.rawValue), .text(ActivityOutcome.renewedAfterAction.rawValue)] + range) {
                (Int(sqlite3_column_int($0, 0)), Int(sqlite3_column_int($0, 1)),
                 Int(sqlite3_column_int($0, 2)), Int(sqlite3_column_int($0, 3)), Int(sqlite3_column_int($0, 4)))
            }
        let counts = totals.first ?? (0, 0, 0, 0, 0)
        let rows = try entries(from: since, through: now, filter: filter, limit: ActivityStore.pageSize,
                               offset: max(0, index) * ActivityStore.pageSize, timestamp: Self.eventTime)
        let connectionCounts = ConnectionCounts(automaticRecoveries: counts.1, recoveriesAfterAction: counts.2,
                                                completedRenewals: counts.3)
        return ActivityPage(entries: rows, oldest: oldest, problems: counts.0,
                            connectionCounts: connectionCounts, renewalAttempts: counts.4)
    }

    func clear() throws {
        try run("DELETE FROM activity")
    }

    private func entries(from start: Date, through end: Date, filter: ActivityFilter, limit: Int, offset: Int,
                         timestamp: String) throws -> [ActivityEntry] {
        try query("""
            SELECT id, started, cause, outcome, seconds, logout, completed, renewal_evidence, logout_code, code_request
              FROM activity
             WHERE \(timestamp) > ? AND \(timestamp) <= ?\(filter.condition)
             ORDER BY \(timestamp) DESC, rowid DESC LIMIT ? OFFSET ?
            """, [.number(start.timeIntervalSince1970), .number(end.timeIntervalSince1970),
                  .integer(limit), .integer(offset)]) { statement in
            guard let id = string(statement, at: 0).flatMap(UUID.init(uuidString:)),
                  let started = date(statement, at: 1),
                  let outcome = string(statement, at: 3).flatMap(ActivityOutcome.init(rawValue:)) else { throw Failure.format }
            let cause = string(statement, at: 2)
            let activityCause = cause.flatMap(ActivityCause.init(rawValue:))
            guard cause == nil || activityCause != nil else { throw Failure.format }
            let logout = try string(statement, at: 5).flatMap(LogoutOutcome.init(rawValue:)).map {
                LogoutResult($0, code: try decoded(LogoutResult.Code.self, statement, at: 8))
            }
            return ActivityEntry(id: id, startedAt: started, cause: activityCause, outcome: outcome,
                                 recoverySeconds: number(statement, at: 4), logout: logout,
                                 completedAt: date(statement, at: 6),
                                 renewalEvidence: try decoded(RenewalEvidence.self, statement, at: 7),
                                 codeRequest: try decoded(CodeRequestReply.self, statement, at: 9))
        }
    }

    private func prune(at now: Date) throws {
        try run("DELETE FROM activity WHERE \(Self.eventTime) <= ?", [.number(now.timeIntervalSince1970 - Self.retention)])
        // Keep unresolved events inside the age window until outcomes can update the same rows.
        try run("""
            DELETE FROM activity WHERE rowid IN (
                SELECT rowid FROM activity ORDER BY outcome IN (?, ?) DESC, \(Self.eventTime) DESC, rowid DESC
                LIMIT -1 OFFSET ?
            )
            """, [.text(ActivityOutcome.waiting.rawValue), .text(ActivityOutcome.renewalNeedsAction.rawValue), .integer(Self.limit)])
    }

    private func transaction(_ write: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do { try write(); try run("COMMIT") }
        catch { try? run("ROLLBACK"); throw error }
    }

    private enum Failure: Error { case database, format }
    private enum Value {
        case text(String)
        case number(Double)
        case integer(Int)
        case null
    }

    private func run(_ sql: String, _ values: [Value] = []) throws {
        _ = try query(sql, values) { _ in () }
    }

    private func query<Row>(_ sql: String, _ values: [Value] = [], read: (OpaquePointer) throws -> Row) throws -> [Row] {
        var raw: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &raw, nil) == SQLITE_OK, let statement = raw else { throw Failure.database }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            let result: Int32
            switch value {
            case .text(let value):
                let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                result = sqlite3_bind_text(statement, position, value, -1, copy)
            case .number(let value): result = sqlite3_bind_double(statement, position, value)
            case .integer(let value): result = sqlite3_bind_int64(statement, position, Int64(value))
            case .null: result = sqlite3_bind_null(statement, position)
            }
            guard result == SQLITE_OK else { throw Failure.database }
        }
        var rows: [Row] = []
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            rows.append(try read(statement))
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else { throw Failure.database }
        return rows
    }

    private func string(_ statement: OpaquePointer, at column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }

    private func encoded<Item: Encodable>(_ item: Item?) throws -> Value {
        guard let item else { return .null }
        return .text(String(decoding: try JSONEncoder().encode(item), as: UTF8.self))
    }

    private func decoded<Item: Decodable>(_ type: Item.Type, _ statement: OpaquePointer, at column: Int32) throws -> Item? {
        guard let value = string(statement, at: column) else { return nil }
        return try JSONDecoder().decode(type, from: Data(value.utf8))
    }

    private func number(_ statement: OpaquePointer, at column: Int32) -> Double? {
        sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : sqlite3_column_double(statement, column)
    }

    private func date(_ statement: OpaquePointer, at column: Int32) -> Date? {
        number(statement, at: column).map(Date.init(timeIntervalSince1970:))
    }
}
