// Test the durable record separately from the live VPN. Each database is isolated.
import Foundation
import SQLite3
import Testing
@testable import KVPNCore

struct ActivityTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func reopeningPreservesEntriesAndMarksAnUnobservedOutcomeUnknown() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("activity.sqlite3").path
        let id = UUID()
        do {
            let database = try ActivityDatabase(path: path, now: now)
            let incident = ActivityEntry(id: id, startedAt: now, cause: .server, outcome: .waiting, recoverySeconds: nil)
            try database.record(.add(incident), at: now)
            #expect(try database.recentProblems(at: now).first?.outcome == .waiting)
        }
        let reopened = try ActivityDatabase(path: path, now: now.addingTimeInterval(60))
        let entry = try #require(reopened.recentProblems(at: now).first)
        #expect(entry.id == id)
        #expect(entry.outcome == .unknown)
        #expect(entry.recoverySeconds == nil)
    }

    @Test func pagingAndFiltersDoNotChangePeriodTotals() throws {
        let database = try ActivityDatabase(path: ":memory:", now: now)
        for index in 0...30 {
            let event = ActivityEntry(id: UUID(), startedAt: now.addingTimeInterval(-Double(index)), cause: .network,
                                      outcome: .automaticRecovery, recoverySeconds: 5)
            try database.record(.add(event), at: now)
        }
        let renewal = ActivityEntry(id: UUID(), startedAt: now, cause: nil, outcome: .renewed, recoverySeconds: nil)
        try database.record(.add(renewal), at: now)
        let since = now.addingTimeInterval(-100)
        let first = try database.page(since: since, through: now, filter: .problems, index: 0)
        let second = try database.page(since: since, through: now, filter: .problems, index: 1)
        let renewals = try database.page(since: since, through: now, filter: .renewals, index: 0)
        #expect(first.entries.count == 30)
        #expect(second.entries.first?.startedAt == now.addingTimeInterval(-30))
        #expect(renewals.entries.map(\.id) == [renewal.id])
        #expect(renewals.connectionCounts == ConnectionCounts(
            automaticRecoveries: 31, recoveriesAfterAction: 0, completedRenewals: 1))
        let recent = try database.recentProblems(at: now)
        #expect(recent.map(\.startedAt) == [now, now.addingTimeInterval(-1), now.addingTimeInterval(-2)])
        let shorter = try database.page(since: now.addingTimeInterval(-1.5), through: now, filter: .all, index: 0)
        #expect(shorter.problems == 2)
        #expect(shorter.connectionCounts.completedRenewals == 1)
    }

    @Test func periodIncludesObservedCompletionsAcrossItsStartBoundary() throws {
        let database = try ActivityDatabase(path: ":memory:", now: now)
        let cutoff = now.addingTimeInterval(-60)
        let started = now.addingTimeInterval(-90)
        let assisted = ActivityEntry(id: UUID(), startedAt: started, cause: .otherSession,
                                     outcome: .waiting, recoverySeconds: nil)
        let renewal = ActivityEntry(id: UUID(), startedAt: started, cause: nil,
                                    outcome: .waiting, recoverySeconds: nil)
        let automatic = ActivityEntry(id: UUID(), startedAt: started, cause: .interruption,
                                      outcome: .automaticRecovery, recoverySeconds: 90, completedAt: now)
        let earlier = ActivityEntry(id: UUID(), startedAt: started, cause: .kaist,
                                    outcome: .automaticRecovery, recoverySeconds: 30, completedAt: cutoff)
        for entry in [assisted, renewal, automatic, earlier] { try database.record(.add(entry), at: now) }

        let assistedAt = now.addingTimeInterval(-20)
        let renewedAt = now.addingTimeInterval(-10)
        let writtenAt = now.addingTimeInterval(5)
        try database.record(.finish(assisted.id, .recoveryAfterAction, 70, completedAt: assistedAt), at: writtenAt)
        try database.record(.finish(renewal.id, .renewed, 80, completedAt: renewedAt), at: writtenAt)

        let page = try database.page(since: cutoff, through: now, filter: .all, index: 0)
        #expect(page.connectionCounts == ConnectionCounts(
            automaticRecoveries: 1, recoveriesAfterAction: 1, completedRenewals: 1))
        #expect(page.count(.all) == 3)
        #expect(page.entries.map(\.id) == [automatic.id, renewal.id, assisted.id])
        #expect(page.entries.map(\.completedAt) == [now, renewedAt, assistedAt])
        #expect(page.entries.allSatisfy { $0.startedAt == started })
    }

    @Test func ageAndEntryLimitsBothExcludeOldEvents() throws {
        let database = try ActivityDatabase(path: ":memory:", now: now)
        let unexpired = ActivityEntry(id: UUID(), startedAt: now.addingTimeInterval(-29 * 86400), cause: .network,
                                      outcome: .ended, recoverySeconds: nil)
        let expired = ActivityEntry(id: UUID(), startedAt: now.addingTimeInterval(-31 * 86400), cause: .network,
                                    outcome: .ended, recoverySeconds: nil)
        try database.record(.add(unexpired), at: now)
        try database.record(.add(expired), at: now)
        let since = now.addingTimeInterval(-90 * 86400)
        let before = try database.page(since: since, through: now, filter: .all, index: 0)
        #expect(before.entries.map(\.id) == [unexpired.id])
        for index in 0...1000 {
            let entry = ActivityEntry(id: UUID(), startedAt: now.addingTimeInterval(-Double(index)), cause: nil,
                                      outcome: .renewed, recoverySeconds: nil)
            try database.record(.add(entry), at: now)
        }
        let after = try database.page(since: since, through: now, filter: .all, index: 0)
        #expect(after.connectionCounts.completedRenewals == 1000)
        #expect(after.problems == 0)
        #expect(after.oldest == now.addingTimeInterval(-999))
    }

    @Test func clearingAnOpenProblemDoesNotRestoreItOnRecovery() throws {
        let database = try ActivityDatabase(path: ":memory:", now: now)
        let entry = ActivityEntry(id: UUID(), startedAt: now, cause: .network, outcome: .waiting, recoverySeconds: nil)
        try database.record(.add(entry), at: now)
        try database.clear()
        try database.record(.finish(entry.id, .automaticRecovery, 10), at: now.addingTimeInterval(10))
        let page = try database.page(since: now, through: now.addingTimeInterval(10), filter: .all, index: 0)
        #expect(page.entries.isEmpty)
        #expect(page.oldest == nil)
        #expect(page.connectionCounts.automaticRecoveries == 0)
    }

    @Test(arguments: [1, 2])
    func upgradedActivityKeepsEarlierRowsAndRenewalEvidenceAcrossReopen(version: Int) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("activity.sqlite3").path
        let earlierID = UUID()
        do {
            var handle: OpaquePointer?
            try #require(sqlite3_open(path, &handle) == SQLITE_OK)
            defer { sqlite3_close(handle) }
            let logoutColumn = version == 2 ? ", logout TEXT" : ""
            let logoutValue = version == 2 ? ", 'succeeded'" : ""
            let oldFormat = """
                CREATE TABLE activity (id TEXT PRIMARY KEY NOT NULL, started REAL NOT NULL, cause TEXT,
                                       outcome TEXT NOT NULL, seconds REAL\(logoutColumn));
                CREATE INDEX activity_started ON activity(started);
                PRAGMA user_version = \(version);
                INSERT INTO activity VALUES ('\(earlierID.uuidString)', \(now.timeIntervalSince1970), NULL, 'renewed', NULL\(logoutValue));
                """
            try #require(sqlite3_exec(handle, oldFormat, nil, nil, nil) == SQLITE_OK)
        }
        let success = UUID()
        let pending = UUID()
        let intervention = UUID()
        let completedAt = now.addingTimeInterval(13)
        do {
            let database = try ActivityDatabase(path: path, now: now)
            for (index, id) in [success, pending, intervention].enumerated() {
                let attempt = ActivityEntry(id: id, startedAt: now.addingTimeInterval(Double(index + 1)),
                                            cause: nil, outcome: .waiting, recoverySeconds: nil)
                try database.record(.add(attempt), at: now)
            }
            try database.record(.logout(success, .succeeded), at: now)
            try database.record(.finish(success, .renewed, 12, completedAt: completedAt), at: completedAt)
            try database.record(.logout(pending, .forced), at: now)
            try database.record(.logout(intervention, .failed), at: now)
            try database.record(.renewalNeedsAction(intervention), at: now)
        }
        let later = now.addingTimeInterval(3 * 86400)
        let reopened = try ActivityDatabase(path: path, now: later)
        let page = try reopened.page(since: now.addingTimeInterval(-1), through: later, filter: .renewals, index: 0)
        #expect(page.count(.renewals) == 4)
        #expect(page.connectionCounts.completedRenewals == 2)
        #expect(page.entries.map(\.id) == [success, intervention, pending, earlierID])
        #expect(page.entries.map(\.outcome) == [.renewed, .renewalNeedsAction, .unknown, .renewed])
        #expect(page.entries.map(\.logout) == [.succeeded, .failed, .forced, version == 2 ? .succeeded : nil])
        #expect(page.entries.map(\.completedAt) == [completedAt, nil, nil, nil])
        #expect(page.entries.first?.recoverySeconds == 12)
    }
}
