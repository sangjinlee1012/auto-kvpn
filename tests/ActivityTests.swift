// Test the durable record separately from the live VPN. Each database is isolated.
import Foundation
import SQLite3
import Testing
@testable import KVPNCore

struct ActivityTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// Checks RNW-4.
    @Test func authenticationFailuresRetainTheirMeaningInSavedRenewals() throws {
        for (event, expected) in [(["kind": "verification", "reason": "missing"], RenewalIssue.signInVerification),
                                  (["kind": "security", "reason": "redirect"], RenewalIssue.signInSecurity),
                                  (["kind": "protocol", "reason": "login-form"], RenewalIssue.signInProtocol),
                                  (["kind": "code", "reason": "no-messages"], RenewalIssue.signInCode(.noMessages))] {
            let database = try ActivityDatabase(path: ":memory:", now: now)
            var evidence = RenewalEvidence(trigger: .scheduled, build: "fixture")
            let problem = Problem.signIn(SignInFailure(workerError: event).afterSMS(true))
            _ = evidence.note(problem.renewalIssue, at: now)
            let entry = ActivityEntry(id: UUID(), startedAt: now, cause: nil, outcome: .renewalNeedsAction,
                                      recoverySeconds: nil, renewalEvidence: evidence)
            try database.record(.add(entry), at: now)
            let saved = try database.page(since: now.addingTimeInterval(-1), through: now, filter: .renewals, index: 0)
            #expect(saved.entries.first?.renewalEvidence?.firstIssue?.issue == expected)
        }
    }

    @Test func problemsAreStoredUnderTheirSavedNames() {
        // Activity rows outlive the app, so each problem keeps the cause and issue names its saved rows use.
        let expected: [(Problem, ActivityCause, RenewalIssue)] = [
            (.noNetwork, .network, .path(.network)),
            (.noAddress(service: "Wi-Fi", savedOn: nil), .network, .path(.network)),
            (.captivePortal(service: "Wi-Fi"), .portal, .path(.portal)),
            (.dnsNotAnswering(service: "Wi-Fi", servers: []), .internet, .path(.internet)),
            (.serverUnreachable, .server, .path(.server)),
            (.keychain(.denied(-25293)), .account, .credentialsUnavailable(keychainStatus: -25293)),
            (.keychain(.missing), .account, .credentialsUnavailable(keychainStatus: errSecItemNotFound)),
            (.noAccount, .account, .credentialsUnavailable(keychainStatus: nil)),
            (.helperUnanswered, .installation, .helperUnavailable),
            (.helperIncompatible(found: FormatVersion(major: 1, minor: 0)), .installation, .helperIncompatible),
            (.network(.routeConflict), .tunnel, .networkConfiguration),
            (.network(.runtimeUnavailable), .installation, .networkConfiguration),
            (.kaistSilent, .kaist, .kaistUnanswered),
            (.signIn(.codeNeeded(unreadable: .permission)), .signIn, .verificationCodeRequired(.permission)),
            (.signIn(.consentNeeded), .otherSession, .replacementConfirmation),
            (.signIn(.consentExpired), .otherSession, .confirmationExpired),
            (.signIn(.accountRejected), .account, .signInAccount),
            (.signIn(.codeRequestRefused), .signIn, .codeRequestRefused),
            (.signIn(.serviceUnreachable(httpStatus: nil, afterSMS: false)), .signIn, .signInNetwork),
            (.signIn(.timedOut), .signIn, .signInTimeout),
            (.sessionExpiredBeforeStart, .signIn, .expiredSession),
        ]
        for (problem, cause, issue) in expected {
            #expect(problem.activityCause == cause, "\(problem)")
            #expect(problem.renewalIssue == issue, "\(problem)")
        }
    }

    @Test func aSavedAmbiguousSMSReasonStillReads() throws {
        // "ambiguous", for codes from several senders, is never written, and saved rows that name it still read.
        let saved = Data(#"{"signInCode":{"_0":"ambiguous"}}"#.utf8)
        let issue = try JSONDecoder().decode(RenewalIssue.self, from: saved)
        #expect(issue == .signInCode(.ambiguous))
        #expect(issue.title == "SMS verification timed out (KVPN sender ambiguous)")
    }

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

    /// Checks STA-7.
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

    /// Checks PRG-7 and STA-8.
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

    /// Checks STA-8.
    @Test func anUnresolvedRenewalSurvivesCrowdingUntilItCanBeCompleted() throws {
        let database = try ActivityDatabase(path: ":memory:", now: now)
        let start = now.addingTimeInterval(-7200)
        let pending = ActivityEntry(id: UUID(), startedAt: start, cause: nil, outcome: .waiting, recoverySeconds: nil)
        try database.record(.add(pending), at: now)
        try database.record(.renewalNeedsAction(pending.id), at: now)
        for index in 0..<1_000 {
            let event = ActivityEntry(id: UUID(), startedAt: now.addingTimeInterval(-Double(index)), cause: .kaist,
                                      outcome: .ended, recoverySeconds: nil)
            try database.record(.add(event), at: now)
        }
        let since = start.addingTimeInterval(-1)
        let unresolved = try database.page(since: since, through: now, filter: .renewals, index: 0)
        #expect(unresolved.entries.map(\.id) == [pending.id])
        #expect(unresolved.count(.all) == 1_000)
        #expect(unresolved.connectionCounts.completedRenewals == 0)

        try database.record(.finish(pending.id, .renewedAfterAction, 7200, completedAt: now), at: now)
        let finished = try database.page(since: since, through: now, filter: .renewals, index: 0)
        #expect(finished.entries.map(\.id) == [pending.id])
        #expect(finished.count(.all) == 1_000)
        #expect(finished.connectionCounts.completedRenewals == 1)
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

    /// Checks PRG-7.
    @Test(arguments: [1, 2, 3, 4])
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
            let logoutColumn = version >= 2 ? ", logout TEXT" : ""
            let logoutValue = version >= 2 ? ", 'succeeded'" : ""
            let completedColumn = version >= 3 ? ", completed REAL" : ""
            let completedValue = version >= 3 ? ", \(now.timeIntervalSince1970)" : ""
            let evidenceColumns = version == 4 ? ", renewal_evidence TEXT, logout_code TEXT" : ""
            let evidenceValues = version == 4 ? ", NULL, NULL" : ""
            let oldFormat = """
                CREATE TABLE activity (id TEXT PRIMARY KEY NOT NULL, started REAL NOT NULL, cause TEXT,
                                       outcome TEXT NOT NULL, seconds REAL\(logoutColumn)\(completedColumn)\(evidenceColumns));
                CREATE INDEX activity_started ON activity(started);
                PRAGMA user_version = \(version);
                INSERT INTO activity VALUES ('\(earlierID.uuidString)', \(now.timeIntervalSince1970), NULL,
                                             'renewed', NULL\(logoutValue)\(completedValue)\(evidenceValues));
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
            try database.record(.logout(success, LogoutResult(.succeeded, code: .http(302))), at: now)
            try database.record(.finish(success, .renewed, 12, completedAt: completedAt), at: completedAt)
            try database.record(.logout(pending, LogoutResult(.forced)), at: now)
            try database.record(.logout(intervention, LogoutResult(.connectionFailed, code: .url(-1004))), at: now)
            var evidence = RenewalEvidence(trigger: .requested, build: "0.3.15 (abc123)")
            evidence.transportStop = TransportStop(seconds: 0.2, graceSignalSent: false, termination: .exit, status: 1,
                                                  hookFailure: HookFailure(stage: .disconnect, kind: .exit, status: 1))
            evidence.networkFailures = [.cleanupPending, .routeObservationFailed]
            _ = evidence.note(.credentialsReady, at: now)
            _ = evidence.note(.path(.network), at: now.addingTimeInterval(1))
            _ = evidence.note(.signInNetwork, at: now.addingTimeInterval(2))
            let repeated = evidence.note(.signInNetwork, at: now.addingTimeInterval(3))
            #expect(!repeated)
            try database.record(.renewalEvidence(intervention, evidence), at: now)
            try database.record(.renewalNeedsAction(intervention), at: now)
            try database.record(.codeRequest(intervention, Self.reply), at: now)
        }
        let later = now.addingTimeInterval(3 * 86400)
        let reopened = try ActivityDatabase(path: path, now: later)
        let page = try reopened.page(since: now.addingTimeInterval(-1), through: later, filter: .renewals, index: 0)
        #expect(page.count(.renewals) == 4)
        #expect(page.connectionCounts.completedRenewals == 2)
        #expect(page.entries.map(\.id) == [success, intervention, pending, earlierID])
        #expect(page.entries.map(\.outcome) == [.renewed, .unknownAfterAction, .unknown, .renewed])
        #expect(page.entries.map(\.logout) == [
            LogoutResult(.succeeded, code: .http(302)), LogoutResult(.connectionFailed, code: .url(-1004)),
            LogoutResult(.forced), version >= 2 ? LogoutResult(.succeeded) : nil
        ])
        #expect(page.entries.map(\.completedAt) == [completedAt, nil, nil, version >= 3 ? now : nil])
        #expect(page.entries.map(\.codeRequest) == [nil, Self.reply, nil, nil])
        #expect(page.entries.map(\.title) == [
            "Scheduled session renewal", "Requested session renewal", "Scheduled session renewal", "Scheduled session renewal"
        ])
        let retained = try #require(page.entries[1].renewalEvidence)
        #expect(retained.build == "0.3.15 (abc123)")
        #expect(retained.milestones == [.credentialsReady: now])
        #expect(retained.firstIssue?.issue == .path(.network))
        #expect(retained.latestIssue?.issue == .signInNetwork)
        #expect(retained.latestIssue?.time == now.addingTimeInterval(2))
        #expect(retained.transportStop?.hookFailure == HookFailure(stage: .disconnect, kind: .exit, status: 1))
        #expect(retained.networkFailures == [.cleanupPending, .routeObservationFailed])
        #expect(page.entries.first?.recoverySeconds == 12)
    }

    /// A reply as the worker reports it: one kept flag, one short text and one hidden phone-number-like text.
    static let reply = CodeRequestReply(worker: [
        "http_status": 200, "json": true, "length": 60,
        "shape": ["object": [["key": ["string": "result"], "value": ["boolean": true]],
                             ["key": ["string": "message"], "value": ["string": "sent"]],
                             ["key": ["string": "phone"], "value": ["hidden": 13]],
                             ["value": ["omitted": 2]]]]])!

    /// Checks SGN-10.
    @Test func aCodeRequestReplyIsSavedWithItsProblemAndReadsBack() throws {
        let reply = Self.reply
        #expect(reply.summary == #"HTTP 200 · JSON, 60 characters · {"result": true, "message": "sent", "phone": <13 characters>, 2 more}"#)
        let database = try ActivityDatabase(path: ":memory:", now: now)
        let added = ActivityEntry(id: UUID(), startedAt: now, cause: .signIn, outcome: .waiting, recoverySeconds: nil,
                                  codeRequest: reply)
        let updated = ActivityEntry(id: UUID(), startedAt: now.addingTimeInterval(1), cause: .signIn, outcome: .waiting,
                                    recoverySeconds: nil)
        try database.record(.add(added), at: now)
        try database.record(.add(updated), at: now)
        let notJSON = try #require(CodeRequestReply(worker: ["http_status": 302, "json": false, "length": 40, "shape": NSNull()]))
        try database.record(.codeRequest(updated.id, notJSON), at: now)
        let page = try database.page(since: now.addingTimeInterval(-1), through: now.addingTimeInterval(1), filter: .problems, index: 0)
        #expect(page.entries.map(\.codeRequest) == [notJSON, reply])
        #expect(notJSON.summary == "HTTP 302 · not JSON, 40 characters")
        #expect(CodeRequestReply(worker: ["http_status": 200, "json": true, "length": 2, "shape": ["unknown": 1]]) == nil)
    }

    @Test func clearingSavedRenewalsReclaimsPagesAndLateObservationsStayRemoved() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("activity.sqlite3")
        let database = try ActivityDatabase(path: file.path, now: now)
        let pending = ActivityEntry(id: UUID(), startedAt: now, cause: nil, outcome: .waiting, recoverySeconds: nil)
        try database.record(.add(pending), at: now)
        for _ in 0..<200 {
            let entry = ActivityEntry(id: UUID(), startedAt: now, cause: nil, outcome: .renewed, recoverySeconds: 20,
                                      logout: LogoutResult(.succeeded, code: .http(200)),
                                      renewalEvidence: RenewalEvidence(trigger: .requested, build: "0.3.15 (abc123)"))
            try database.record(.add(entry), at: now)
        }
        let before = try #require(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
        try database.clear()
        try database.record(.renewalEvidence(pending.id, RenewalEvidence(trigger: .requested, build: "0.3.15")), at: now)
        try database.record(.logout(pending.id, LogoutResult(.succeeded, code: .http(200))), at: now)
        try database.record(.finish(pending.id, .renewed, 1, completedAt: now), at: now)
        let after = try #require(FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int)
        let page = try database.page(since: now.addingTimeInterval(-1), through: now, filter: .renewals, index: 0)
        #expect(page.entries.isEmpty)
        #expect(after < before)
        #expect(!FileManager.default.fileExists(atPath: file.path + "-wal"))
    }
}
