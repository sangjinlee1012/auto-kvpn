// Exercise the real controller with a synthetic clock, path, authentication and helper. No system changes.
import Foundation
import Testing
@testable import KVPNCore

struct ControllerTests {
    @Test func recentDiagnosticsAlwaysFitTheCommandProtocolAndKeepTheLatestMessage() throws {
        let fixture = ControllerFixture()
        for index in 0..<250 { fixture.controller.note("\(index) " + String(repeating: "문제 ", count: 100)) }
        let bytes = fixture.controller.handle(["operation": "activity"]).encoded()
        #expect(bytes.count + 1 <= maximumMessage)
        #expect(fixture.controller.activity.last?.contains("249 ") == true)
    }
    @Test func retryAfterLoggedOutCleanupFailureDoesNotResumeAMissingSession() {
        let fixture = ControllerFixture()
        fixture.initial.desired = true
        fixture.helper.network = .failed(.unclassified)
        fixture.controller.refresh()
        fixture.controller.retryNow()
        fixture.advance(2)
        #expect(!fixture.requests.contains(.resume))
        #expect(fixture.requests.contains(.stop))
        #expect(fixture.authentication.starts == 1)
    }

    @Test func requestedRenewalVerifiesOneReplacementAndInvalidatesTheOldConfirmation() throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        let consent = try #require(fixture.controller.display.renewableSession)
        let requestedAt = fixture.now
        fixture.delayedLogout = true
        fixture.controller.renewSession(consent)
        fixture.controller.renewSession(consent)
        #expect(fixture.requests.filter { $0 == .stop }.count == 1)
        #expect(fixture.controller.display.renewableSession == nil)
        #expect(fixture.authentication.starts == 1)

        let transport = TransportStop(seconds: 8.25, graceSignalSent: true, termination: .signal, status: 9)
        fixture.helper.transport = .loggingOut
        fixture.helper.lastStop = StopEvidence(transport: transport, logout: nil)
        fixture.controller.refresh()
        #expect(fixture.authentication.starts == 1)
        #expect(fixture.activityChanges.contains {
            if case .renewalEvidence(_, let evidence) = $0 { return evidence.transportStop == transport }
            return false
        })
        fixture.helper.transport = .stopped
        fixture.helper.lastStop = StopEvidence(transport: transport, logout: LogoutResult(.succeeded, code: .http(302)))
        fixture.advance(2)
        #expect(fixture.authentication.starts == 2)
        fixture.now.addTimeInterval(2)
        fixture.authentication.event?(["event": "requesting-code"])
        fixture.authentication.event?(["event": "code-requested", "delivery": "sms", "reply": [
            "http_status": 200, "json": true, "length": 16,
            "shape": ["object": [["key": ["string": "result"], "value": ["boolean": true]]]]]])
        fixture.deferredProbes = true
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.statistics.requestedRenewals == 0)
        #expect(fixture.controller.display.renewableSession == nil)
        let reply = try #require(fixture.probeReplies.first)
        reply(.answer(12))
        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.controller.display.renewableSession != consent)
        fixture.controller.renewSession(consent)
        #expect(fixture.requests.filter { $0 == .stop }.count == 1)
        #expect(fixture.controller.statistics.interruptionsToday == 0)
        #expect(fixture.controller.statistics.renewalCount(in: .hour, at: fixture.now) == 1)
        let statistics = fixture.controller.status().statistics
        #expect(statistics.expiryRenewals == 0)
        #expect(statistics.requestedRenewals == 1)

        let database = try ActivityDatabase(path: ":memory:", now: fixture.now)
        for change in fixture.activityChanges { try database.record(change, at: fixture.now) }
        let page = try database.page(since: requestedAt.addingTimeInterval(-1), through: fixture.now, filter: .renewals, index: 0)
        #expect(page.connectionCounts == ConnectionCounts(automaticRecoveries: 0, recoveriesAfterAction: 0, completedRenewals: 1))
        let entry = try #require(page.entries.first)
        #expect(page.entries.count == 1)
        #expect(entry.outcome == .renewed)
        #expect(entry.logout == LogoutResult(.succeeded, code: .http(302)))
        #expect(entry.completedAt == fixture.now)
        #expect(entry.renewalEvidence?.trigger == .requested)
        #expect(entry.codeRequest?.summary == #"HTTP 200 · JSON, 16 characters · {"result": true}"#)
        #expect(entry.renewalEvidence?.transportStop == transport)
        #expect(entry.renewalEvidence?.milestones == [
            .credentialsReady: requestedAt,
            .previousSessionStopped: requestedAt.addingTimeInterval(2),
            .signInStarted: requestedAt.addingTimeInterval(2),
            .smsRequested: requestedAt.addingTimeInterval(4),
            .sessionAccepted: requestedAt.addingTimeInterval(4),
            // The helper's reply to start reports the configured tunnel.
            .tunnelConfigured: requestedAt.addingTimeInterval(4)
        ])
    }

    /// A worker line the app does not read is noted, naming a known kind and never the text of an unknown one,
    /// and the worker's own diagnostic reaches the same messages.
    @Test func unreadableWorkerEventsAreNotedWithoutTheirText() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "fixture-secret"])
        #expect(fixture.controller.activity.last?.hasSuffix("The sign-in worker sent an event of a kind this app does not know. It was not read.") == true)
        fixture.authentication.event?(["event": "replacement"])
        #expect(fixture.controller.activity.last?.hasSuffix("The sign-in worker sent a replacement event whose fields this app cannot read. It was not read.") == true)
        fixture.authentication.note?("The sign-in worker exited with status 1 without reporting a result.")
        #expect(fixture.controller.activity.last?.hasSuffix("without reporting a result.") == true)
        #expect(!fixture.controller.activity.contains { $0.contains("fixture-secret") })
    }

    /// KAIST's form about another session is noted by its fields' types and names, so that a replacement that fails
    /// can be traced to the form KAIST showed.
    @Test func theOtherSessionsFormIsNotedByItsFields() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "replacement", "expires_at": fixture.now.timeIntervalSince1970 + 300, "fields": [
            ["type": ["string": "checkbox"], "name": ["string": "postfixSID"]],
            ["type": ["string": "hidden"], "name": ["hidden": 32]]
        ]])
        #expect(fixture.controller.activity.contains {
            $0.hasSuffix(#"has these fields, as type and name: "checkbox" "postfixSID", "hidden" <32 characters>."#)
        })
        #expect(fixture.controller.display.deadline != nil)
    }

    @Test func renewalReusesTheCredentialUntilDisconnectOrAnAccountRejection() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.passwordReads == 1)
        fixture.passwordError = KVPNError.message("Keychain is unavailable now.")
        fixture.endSessionAtExpiry()
        #expect(fixture.authentication.starts == 2)
        #expect(fixture.passwordReads == 1)
        fixture.authentication.event?(["event": "error", "kind": "account", "reason": "rejected"])
        fixture.controller.retryNow()
        #expect(fixture.passwordReads == 2)
        #expect(fixture.controller.display.connection == .actionRequired)
        fixture.controller.disconnect()
        fixture.controller.connect()
        #expect(fixture.passwordReads == 3)
    }

    @Test func credentialRepairDuringRenewalPreservesAssistedCountsAndActivity() throws {
        let fixture = ControllerFixture()
        fixture.kaistAnswers = [10, 12]
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        fixture.endSessionAtExpiry()
        fixture.authentication.event?(["event": "error", "kind": "account", "reason": "rejected"])
        try fixture.controller.updateAccount(username: "synthetic", realm: "KAIST Members", savedPassword: "repaired")
        fixture.authentication.event?(["event": "replacement", "expires_at": fixture.now.timeIntervalSince1970 + 300])
        fixture.confirmReplacement()
        fixture.deliverSession()
        fixture.advance(2)
        let stats = fixture.controller.statistics
        #expect(stats.automaticRecoveries == 0)
        #expect(stats.recoveriesNeedingAttention == 1)
        #expect(stats.scheduledRenewals == 1)
        #expect(stats.recoveries(in: .hour, at: fixture.now).filter(\.neededAttention).count == 1)
        #expect(stats.renewalCount(in: .hour, at: fixture.now) == 1)
        #expect(fixture.activityChanges.contains {
            if case .finish(_, .renewedAfterAction, _, _) = $0 { return true }
            return false
        })
        #expect(fixture.activityChanges.contains {
            if case .finish(_, .recoveryAfterAction, _, _) = $0 { return true }
            return false
        })
        #expect(!fixture.activityChanges.contains {
            if case .finish(_, .ended, _, _) = $0 { return true }
            return false
        })
    }

    /// After an upgrade the app adopts the helper's session without having read the password. It reads it
    /// at once, without a dialog, so a Keychain grant lost with the rebuild is fixed while the person is
    /// likely present. The working tunnel and its checks continue.
    @Test func anAdoptedSessionChecksTheSavedPasswordAtOnceAndKeepsItsTunnel() throws {
        let fixture = ControllerFixture()
        fixture.passwordError = CredentialAccessError.passwordUnavailable(-25293)
        fixture.kaistAnswers = [10, 12]
        fixture.adoptConnectedSession()
        #expect(fixture.passwordReads == 1)
        // The working tunnel stays Connected. The Keychain warning is shown with the renewal it stops and the fix
        // that shows macOS's dialog at once.
        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.controller.display.problem?.fix == .allowKeychainAccess)
        #expect(fixture.controller.display.warning?.hasPrefix("The renewal at ") == true)
        // The reinstall's Keychain denial, whose sentence `DisplayTests` checks.
        #expect(fixture.controller.display.problem == .keychain(.denied(-25293)))
        #expect(fixture.controller.display.renewableSession == nil)
        fixture.measure()
        #expect(fixture.controller.statistics.kaist.last?.milliseconds == 12)
        #expect(fixture.controller.statistics.interruptionsToday == 0)
        fixture.passwordError = nil
        try fixture.controller.updateAccount(username: "synthetic", realm: "KAIST Members", savedPassword: "authorized")
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.authentication.starts == 0)
        #expect(!fixture.requests.contains(.stop))
        #expect(fixture.controller.statistics.recoveriesNeedingAttention == 0)
        #expect(fixture.controller.statistics.interruptionsToday == 0)
    }

    @Test func anAdoptedSessionReadsTheSavedPasswordOnce() {
        let fixture = ControllerFixture()
        fixture.adoptConnectedSession()
        fixture.advance(10)
        fixture.advance(10)
        #expect(fixture.passwordReads == 1)
        #expect(fixture.controller.display.connection == .connected)
    }

    /// A Keychain warning still open when KAIST ends the session becomes the renewal's own record. Once
    /// access is allowed, the renewal signs in without stopping or logging out anything.
    @Test func aKeychainWarningOpenAtExpiryHoldsTheRenewalUntilAccessIsAllowed() throws {
        let fixture = ControllerFixture()
        fixture.passwordError = CredentialAccessError.passwordUnavailable(-25293)
        fixture.adoptConnectedSession()
        fixture.endSessionAtExpiry()
        #expect(fixture.authentication.starts == 0)
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.problem?.fix == .allowKeychainAccess)
        // Retry Now would repeat the silent read that macOS refused, so it is not offered.
        #expect(!fixture.controller.display.actions.contains(.retryNow))
        let database = try ActivityDatabase(path: ":memory:", now: fixture.now)
        for change in fixture.activityChanges { try database.record(change, at: fixture.now) }
        let page = try database.page(since: fixture.now.addingTimeInterval(-1), through: fixture.now, filter: .renewals, index: 0)
        let entry = try #require(page.entries.first)
        #expect(page.entries.count == 1)
        #expect(entry.outcome == .renewalNeedsAction)
        #expect(entry.renewalEvidence?.trigger == .scheduled)
        #expect(entry.renewalEvidence?.firstIssue?.issue == .credentialsUnavailable(keychainStatus: -25293))
        fixture.passwordError = nil
        try fixture.controller.updateAccount(username: "synthetic", realm: "KAIST Members", savedPassword: "authorized")
        #expect(fixture.authentication.starts == 1)
        #expect(!fixture.requests.contains(.stop))
    }

    @Test func savingTheCurrentAccountsPasswordPreservesItsWorkingTunnel() throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        let requests = fixture.requests
        try fixture.controller.updateAccount(username: "synthetic", realm: "KAIST Members", savedPassword: "updated")
        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.requests == requests)
        #expect(fixture.controller.statistics.recoveriesNeedingAttention == 0)
    }

    @Test func aRetainedTunnelRecoveryDuringAKeychainWarningMatchesSavedActivity() throws {
        let fixture = ControllerFixture()
        fixture.passwordError = KVPNError.message("Allow Keychain access.")
        fixture.kaistAnswers = [10, nil, nil, 12]
        fixture.adoptConnectedSession()
        // Two silent checks rebuild the retained transport while the Keychain warning stays open.
        fixture.measure()
        fixture.now.addTimeInterval(10)
        fixture.measure()
        #expect(fixture.requests.filter { $0 == .resume }.count == 1)
        fixture.helper.transport = .connected(TransportID(startedAt: fixture.now))
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.controller.display.problem?.fix == .account)
        #expect(fixture.controller.statistics.automaticRecoveries == 1)
        #expect(fixture.controller.statistics.recoveriesNeedingAttention == 0)
        let database = try ActivityDatabase(path: ":memory:", now: fixture.now)
        for change in fixture.activityChanges { try database.record(change, at: fixture.now) }
        let first = try database.page(since: fixture.now.addingTimeInterval(-3600), through: fixture.now, filter: .all, index: 0)
        #expect(first.connectionCounts == ConnectionCounts(automaticRecoveries: 1, recoveriesAfterAction: 0, completedRenewals: 0))
        #expect(first.entries.contains { $0.cause == .kaist && $0.outcome == .automaticRecovery })
        fixture.activityChanges.removeAll()
        fixture.passwordError = nil
        try fixture.controller.updateAccount(username: "synthetic", realm: "KAIST Members", savedPassword: "authorized")
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.authentication.starts == 0)
        for change in fixture.activityChanges { try database.record(change, at: fixture.now) }
        let final = try database.page(since: fixture.now.addingTimeInterval(-3600), through: fixture.now, filter: .all, index: 0)
        #expect(fixture.controller.statistics.automaticRecoveries == 1)
        #expect(fixture.controller.statistics.recoveriesNeedingAttention == 0)
        #expect(final.connectionCounts == ConnectionCounts(automaticRecoveries: 1, recoveriesAfterAction: 0, completedRenewals: 0))
    }

    @Test(arguments: ["network", "transport"])
    func credentialWarningDoesNotStopCheckingARetainedTransportAfterRecovery(change: String) {
        let fixture = ControllerFixture()
        fixture.passwordError = KVPNError.message("Allow Keychain access.")
        fixture.kaistAnswers = change == "transport" ? [10, nil, nil, 14] : [10, 14]
        fixture.adoptConnectedSession()
        if change == "transport" {
            fixture.measure()
            fixture.measure()
            #expect(fixture.requests.filter { $0 == .resume }.count == 1)
        } else { fixture.controller.networkChanged(true) }
        fixture.helper.transport = .connected(TransportID(startedAt: fixture.now))
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.controller.display.problem?.fix == .account)
        #expect(fixture.controller.statistics.kaist.last?.milliseconds == 14)
        // Like any rebuild of a working tunnel, the recovery is automatic. The warning is not its cause.
        #expect(fixture.controller.statistics.automaticRecoveries == 1)
        #expect(fixture.controller.statistics.recoveriesNeedingAttention == 0)
        #expect(fixture.authentication.starts == 0)
    }

    @Test func repeatedWaitingProducesOneProblemWithARecoveryOutcome() throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        fixture.controller.networkChanged(false)
        fixture.advance(10)
        fixture.advance(10)
        #expect(fixture.activityChanges.count == 1)
        guard case .add(let entry) = try #require(fixture.activityChanges.first) else {
            Issue.record("Expected a problem entry")
            return
        }
        #expect(entry.cause == .network)
        #expect(entry.outcome == .waiting)
        fixture.kaistAnswers = [12]
        fixture.controller.networkChanged(true)
        fixture.helper.transport = .connected(fixture.helper.transport.id!)
        fixture.advance(2)
        #expect(fixture.activityChanges.count == 2)
        guard case .finish(let id, let outcome, let duration, let completedAt) = try #require(fixture.activityChanges.last) else {
            Issue.record("Expected the same problem to finish")
            return
        }
        #expect(id == entry.id)
        #expect(outcome == .automaticRecovery)
        #expect(duration == 22)
        #expect(completedAt == fixture.now)
    }

    /// The history tells the time the person could have helped with from the time that needed only waiting, as the
    /// state icon does.
    @Test func theHistoryFollowsWhoMovesTheConnectionOn() throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "requesting-code"])
        fixture.authentication.event?(["event": "code", "automatic": true, "deadline": fixture.now.addingTimeInterval(200).timeIntervalSince1970])
        fixture.advance(10)
        #expect(fixture.controller.statistics.intervals(at: fixture.now).last?.state == .recovering)
        // The text is late: the person can type the code, and Messages is still read.
        fixture.advance(15)
        fixture.advance(10)
        #expect(fixture.controller.statistics.intervals(at: fixture.now).last?.state == .helpPossible)
    }

    @Test func aPausedAuthenticationRemainsObservedWhileHeartbeatRepliesArrive() throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "error", "kind": "account", "reason": "rejected"])
        let start = fixture.now
        for _ in 0..<12 { fixture.advance(10) }
        let interval = try #require(fixture.controller.statistics.intervals(at: fixture.now).last)
        #expect(interval.state == .needsAttention)
        #expect(interval.start == start)
        #expect(interval.end == fixture.now)
        #expect(fixture.authentication.starts == 1)
    }

    @Test func comparisonIsExplicitCoalescedAndDoesNotAuthenticate() {
        let fixture = ControllerFixture()
        fixture.controller.compareRoutes {}
        #expect(fixture.comparisons.isEmpty)
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.comparisons.isEmpty)
        fixture.controller.compareRoutes {}
        fixture.controller.compareRoutes {}
        #expect(fixture.comparisons.count == 1)
        #expect(fixture.comparisons.first?.server == "192.0.2.53")
        #expect(fixture.comparisons.first?.tunnel == "utun7")
        #expect(fixture.comparisons.first?.physical == "en0")
        #expect(fixture.comparisons.first?.seconds == KAISTQuestion.budget)
        #expect(fixture.authentication.starts == 1)
        fixture.comparisonReplies.removeFirst()(.answer(20), .answer(35))
        #expect(!fixture.controller.display.comparing)
        #expect(fixture.controller.statistics.comparisons.last?.extraMilliseconds == -15)
        fixture.controller.compareRoutes {}
        fixture.comparisonReplies.removeFirst()(.answer(20), .answer(nil))
        #expect(fixture.controller.statistics.comparisons.last?.extraMilliseconds == nil)
        // The route without an answer keeps its reason, for the panel and the diagnostic messages.
        #expect(fixture.controller.statistics.comparisons.last?.failures == ["No answer from 192.0.2.53 directly within 5 s."])
        #expect(fixture.controller.activity.last?.hasSuffix("Route comparison: No answer from 192.0.2.53 directly within 5 s.") == true)
    }

    @Test func comparisonFromAnOldNetworkIsDiscardedBeforeAnotherCanStart() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        fixture.controller.compareRoutes {}
        fixture.controller.networkChanged(false)
        fixture.controller.compareRoutes {}
        #expect(fixture.comparisons.count == 1)
        fixture.comparisonReplies.removeFirst()(.answer(30), .answer(10))
        #expect(!fixture.controller.display.comparing)
        #expect(fixture.controller.statistics.comparisons.isEmpty)
    }

    @Test func comparisonCannotBeAttributedToAReplacementTunnelWithTheSameInterface() {
        let fixture = ControllerFixture()
        fixture.kaistAnswers = [10, nil, nil, 15]
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        fixture.controller.compareRoutes {}
        fixture.measure()
        fixture.measure()
        fixture.helper.transport = .connected(fixture.helper.transport.id!)
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        fixture.comparisonReplies.removeFirst()(.answer(30), .answer(10))
        #expect(fixture.controller.statistics.comparisons.isEmpty)
        #expect(fixture.controller.display.comparisonNote != nil)
    }

    /// A working session is never logged out early. Renewal begins when
    /// KAIST has ended the session and its transport has closed, and it is counted once the new tunnel answers.
    @Test func aSessionIsRenewedAfterKAISTEndsItAtExpiryWithoutALogout() throws {
        let fixture = ControllerFixture()
        let signedInAt = fixture.now
        fixture.controller.connect()
        fixture.now.addTimeInterval(20)
        fixture.deliverSession(authenticatedAt: signedInAt)
        fixture.advance(2)
        let expiry = signedInAt.addingTimeInterval(36_000)
        #expect(fixture.controller.renewsAt == expiry)
        #expect(fixture.controller.display.connection == .connected)
        fixture.advance(expiry.timeIntervalSince(fixture.now) - 1)
        fixture.helper.endSession()
        fixture.advance(31)
        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.authentication.starts == 1)
        let ended = fixture.now
        fixture.helper.transport = .stopped
        fixture.controller.refresh()
        #expect(fixture.authentication.starts == 2)
        #expect(!fixture.requests.contains(.stop))
        // The renewal is shown, and reported to scripts, as Renewing.
        #expect(fixture.controller.display.connection == .renewing)
        #expect(fixture.controller.status().connection == .renewing)
        let added = fixture.activityChanges.compactMap { change -> ActivityEntry? in
            if case .add(let entry) = change { return entry }
            return nil
        }
        let entry = try #require(added.first)
        #expect(added.count == 1)
        #expect(entry.startedAt == ended)
        #expect(entry.outcome == .waiting)
        #expect(entry.cause == nil)
        #expect(entry.renewalEvidence?.trigger == .scheduled)
        fixture.now.addTimeInterval(4)
        fixture.deferredProbes = true
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.statistics.scheduledRenewals == 0)
        fixture.probeReplies.removeFirst()(.answer(12))
        #expect(fixture.controller.statistics.scheduledRenewals == 1)
        #expect(fixture.controller.statistics.automaticRecoveries == 0)
        #expect(fixture.controller.statistics.interruptionsToday == 0)
        guard case .finish(let finishedID, .renewed, let seconds, let completedAt) = try #require(fixture.activityChanges.last) else {
            Issue.record("Expected a verified renewal")
            return
        }
        #expect(finishedID == entry.id)
        #expect(seconds == 6)
        #expect(completedAt == ended.addingTimeInterval(6))
        #expect(!fixture.requests.contains(.stop))
        #expect(!fixture.activityChanges.contains {
            if case .logout = $0 { return true }
            return false
        })
    }

    @Test func aRenewalConflictRecordsTheActualRecoveryAfterAction() {
        let fixture = ControllerFixture()
        fixture.kaistAnswers = [10, 12]
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        fixture.endSessionAtExpiry()
        fixture.authentication.event?(["event": "replacement", "expires_at": fixture.now.timeIntervalSince1970 + 60])
        #expect(fixture.authentication.confirmations == 0)
        #expect(fixture.controller.statistics.scheduledRenewals == 0)
        fixture.confirmReplacement()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.controller.statistics.scheduledRenewals == 1)
        #expect(fixture.controller.statistics.automaticRecoveries == 0)
        #expect(fixture.controller.statistics.recoveriesNeedingAttention == 1)
        #expect(fixture.activityChanges.contains {
            if case .finish(_, .renewedAfterAction, _, _) = $0 { return true }
            return false
        })
        #expect(fixture.activityChanges.contains {
            if case .finish(_, .recoveryAfterAction, _, _) = $0 { return true }
            return false
        })
    }

    /// The command's four operations reach the controller, and any other request is refused.
    @Test func theCommandOffersOnlyItsFourOperations() {
        let fixture = ControllerFixture()
        guard case .status = fixture.controller.handle(["operation": "connect"]) else { Issue.record("connect refused"); return }
        #expect(fixture.controller.settings.desired)
        guard case .status = fixture.controller.handle(["operation": "status"]) else { Issue.record("status refused"); return }
        guard case .activity = fixture.controller.handle(["operation": "activity"]) else { Issue.record("activity refused"); return }
        guard case .status = fixture.controller.handle(["operation": "disconnect"]) else { Issue.record("disconnect refused"); return }
        #expect(!fixture.controller.settings.desired)
        #expect(fixture.controller.handle(["operation": "submitCode"]) == .error("Unsupported operation."))
        #expect(fixture.controller.handle(["operation": "connect", "password": "synthetic"]) == .error("Invalid request."))
        #expect(fixture.controller.handle([:]) == .error("Invalid request."))
    }

    @Test func aFailedSaveIsNotReportedAsAnAcceptedCommand() {
        let fixture = ControllerFixture()
        fixture.saveError = KVPNError.message("Disk unavailable.")
        guard case .error = fixture.controller.handle(["operation": "connect"]) else { Issue.record("connect was accepted"); return }
        #expect(fixture.authentication.starts == 0)
        guard case .error = fixture.controller.handle(["operation": "disconnect"]) else { Issue.record("disconnect was accepted"); return }
        #expect(fixture.requests.contains(.stop))
    }

    @Test func connectWithoutNetworkWaitsWithoutRequestingACode() {
        let fixture = ControllerFixture()
        fixture.network = nil
        fixture.controller.connect()
        #expect(fixture.saved.desired)
        #expect(fixture.controller.display.connection == .waiting)
        #expect(fixture.authentication.starts == 0)
        fixture.network = NetworkObservation(service: "Wi-Fi", interface: "en0", address: "192.0.2.10", dnsServers: ["192.0.2.1"])
        fixture.controller.networkChanged(true)
        fixture.advance(2)
        #expect(fixture.authentication.starts == 1)
    }

    @Test func unreachableServerNeverRequestsACodeAndRetriesWithBoundedDelay() {
        let fixture = ControllerFixture()
        fixture.server = .unreachable(.noAnswer(seconds: 5))
        fixture.controller.connect()
        #expect(fixture.controller.display.connection == .waiting)
        #expect(fixture.controller.display.problem?.link == .server)
        #expect(fixture.authentication.starts == 0)
        for _ in 0..<8 { fixture.advance(30) }
        #expect(fixture.authentication.starts == 0)
        #expect(fixture.pathChecks >= 8)
        fixture.server = .reachable(milliseconds: 8)
        fixture.advance(30)
        #expect(fixture.authentication.starts == 1)
    }

    @Test func replacementContinuesTheVerifiedAttemptWithoutAnotherSignIn() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "replacement", "expires_at": fixture.now.addingTimeInterval(120).timeIntervalSince1970])
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.problem?.fix == .replaceSession)
        #expect(!fixture.controller.display.actions.contains(.retryNow))
        #expect(fixture.controller.display.links[.signIn] != false)
        fixture.controller.retryNow()
        fixture.advance(30)
        #expect(fixture.authentication.confirmations == 0)
        fixture.confirmReplacement()
        fixture.confirmReplacement()
        #expect(fixture.authentication.confirmations == 1)
        #expect(fixture.authentication.starts == 1)
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
    }

    @Test func restartAndAutomaticRetryNeverGrantReplacementConsent() {
        let fixture = ControllerFixture()
        fixture.initial.desired = true
        fixture.controller.refresh()
        fixture.authentication.event?(["event": "error", "kind": "network", "reason": "unreachable"])
        fixture.advance(30)
        #expect(fixture.authentication.starts == 2)
        #expect(fixture.authentication.confirmations == 0)
    }

    @Test func clickingExpiredConfirmationKeepsReplacementAvailableForFreshSignIn() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "replacement", "expires_at": fixture.now.addingTimeInterval(120).timeIntervalSince1970])
        fixture.advance(121)
        #expect(fixture.authentication.confirmations == 0)
        #expect(fixture.controller.display.problem?.fix == .restartReplacement)
        #expect(fixture.controller.display.problem == .signIn(.consentExpired))
        #expect(fixture.controller.display.deadline == nil)
        #expect(!fixture.controller.display.actions.contains(.retryNow))
        #expect(fixture.authentication.starts == 1)
        fixture.confirmReplacement()
        #expect(fixture.authentication.starts == 2)
        #expect(fixture.authentication.confirmations == 0)
    }

    @Test func workerExpiryKeepsReplacementAvailableEvenWhenThePanelIsClosed() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "replacement", "expires_at": fixture.now.addingTimeInterval(300).timeIntervalSince1970])
        fixture.authentication.event?(["event": "error", "kind": "replacement-expired"])
        fixture.advance(3600)
        #expect(fixture.controller.display.problem?.fix == .restartReplacement)
        #expect(fixture.authentication.starts == 1)
        fixture.confirmReplacement()
        #expect(fixture.authentication.starts == 2)
        #expect(fixture.authentication.confirmations == 0)
    }

    @Test func anExpiredCodePromptCannotSubmitToTheNextAttempt() throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "code", "automatic": false])
        let expired = try #require(fixture.controller.display.codePrompt)
        fixture.authentication.event?(["event": "error", "kind": "code"])
        #expect(fixture.controller.display.codePrompt == nil)
        #expect(fixture.controller.display.actions.contains(.retryNow))
        fixture.controller.retryNow()
        fixture.authentication.event?(["event": "code", "automatic": false])
        let current = try #require(fixture.controller.display.codePrompt)
        #expect(throws: KVPNError.self) { try fixture.controller.submitCode("123456", for: expired) }
        #expect(fixture.authentication.submitted == 0)
        try fixture.controller.submitCode("654321", for: current)
        #expect(fixture.authentication.submitted == 1)
        #expect(fixture.controller.display.codePrompt == nil)
    }

    @Test func captivePortalAsksThePersonToSignInToTheNetwork() {
        let fixture = ControllerFixture()
        fixture.internet = .captivePortal
        fixture.server = .unreachable(.noAnswer(seconds: 5))
        fixture.controller.connect()
        #expect(fixture.controller.display.mover == .appOrPerson(.networkSignIn))
        #expect(fixture.controller.display.title == "Waiting for network sign-in")
        #expect(fixture.controller.display.problem?.fix == .signInPage)
        #expect(fixture.controller.status().fix == "sign-in-page")
        // Signing in to the portal is noticed by the next check, without Retry Now.
        fixture.internet = .reachable(milliseconds: 9)
        fixture.server = .reachable(milliseconds: 8)
        fixture.advance(30)
        #expect(fixture.authentication.starts == 1)
    }

    @Test func unreadableMessagesOffersTheMatchingSettingUntilTheCodeTimesOut() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "code", "automatic": false, "reason": "permission",
                                       "deadline": fixture.now.timeIntervalSince1970 + 300])
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.codePrompt != nil)
        #expect(!fixture.controller.display.actions.contains(.retryNow))
        let cancellations = fixture.authentication.cancellations
        fixture.controller.retryNow()
        #expect(fixture.authentication.cancellations == cancellations)
        // The worker sends only the reason, and the app's problem names the setting.
        #expect(fixture.controller.display.problem == .signIn(.codeNeeded(unreadable: .permission)))
        #expect(fixture.controller.status().fix == "full-disk-access")
        fixture.authentication.event?(["event": "error", "kind": "code", "reason": "permission"])
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.problem == .signIn(.codeTimedOut(unreadable: .permission)))
        #expect(fixture.controller.display.fix == .fullDiskAccess)
        #expect((fixture.controller.display.codePrompt == nil))
        #expect(fixture.controller.display.actions.contains(.retryNow))
    }

    /// The worker's error codes become the app's problems, whose sentences the app owns.
    @Test func theWorkersErrorCodesBecomeTheirProblems() {
        let cases: [([String: Any], Problem)] = [
            (["kind": "protocol", "reason": "login-form"], .signIn(.pageChanged(.loginForm))),
            (["kind": "protocol", "reason": "http", "http_status": 404], .signIn(.serviceRejected(httpStatus: 404))),
            (["kind": "security", "reason": "certificate"], .signIn(.certificateRejected)),
            (["kind": "session", "reason": "kept"], .signIn(.otherSessionNotReplaced)),
            // Only an identifier survives, so page content cannot reach the menu or a notification.
            (["kind": "unexpected", "error_type": "<b>page text</b>"], .signIn(.unexpected(errorType: "error"))),
        ]
        for (event, problem) in cases {
            let fixture = ControllerFixture()
            fixture.controller.connect()
            fixture.authentication.event?(["event": "error"].merging(event) { $1 })
            #expect(fixture.controller.display.connection == .actionRequired)
            #expect(fixture.controller.display.problem == problem)
            #expect(!fixture.controller.display.sentence.contains("page text"))
        }
    }

    /// While Messages is read the panel shows progress and offers Enter Verification Code…. The runner's one
    /// timer asks for the code from the iPhone 20 s after the request, and a code read from Messages ends the
    /// prompt, so no typed code follows it.
    @Test func automaticCodeWaitOffersTypingAndAsksForItWhenTheTextIsLate() throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "requesting-code"])
        fixture.authentication.event?(["event": "code", "automatic": true,
                                       "deadline": fixture.now.addingTimeInterval(300).timeIntervalSince1970])
        #expect(fixture.controller.display.connection == .connecting)
        #expect(fixture.controller.display.problem == nil)
        let prompt = try #require(fixture.controller.display.codePrompt)
        fixture.now.addTimeInterval(20)
        fixture.controller.timerFired()
        #expect(fixture.controller.display.mover == .appOrPerson(.smsCode))
        #expect(fixture.controller.display.fix == .enterCode)
        #expect(fixture.controller.display.codePrompt == prompt)
        fixture.authentication.event?(["event": "code-read"])
        #expect(fixture.controller.display.codePrompt == nil)
        #expect(throws: KVPNError.self) { try fixture.controller.submitCode("123456", for: prompt) }
        #expect(fixture.authentication.submitted == 0)
        #expect(fixture.authentication.starts == 1)
    }

    @Test func missingPasswordPointsToAccountSettings() {
        let fixture = ControllerFixture()
        fixture.passwordError = KVPNError.message("No KAIST password is saved.")
        fixture.controller.connect()
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.problem?.fix == .account)
        #expect(fixture.authentication.starts == 0)
    }

    @Test func repeatedConnectDoesNotOverlapAuthentication() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.controller.connect()
        fixture.controller.refresh()
        #expect(fixture.authentication.starts == 1)
    }

    @Test func repeatedConnectKeepsTheHealthyTransportAndDoesNotRequestAnotherCode() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        fixture.controller.connect()
        fixture.controller.connect()
        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.authentication.starts == 1)
        #expect(fixture.requests.starts == 1)
        #expect(!fixture.requests.contains(.resume))
    }

    @Test func existingSessionIsResumedBeforeRequestingAnotherCode() {
        let fixture = ControllerFixture()
        fixture.helper.session = .held(SessionTimes(startedAt: fixture.now, expiresAt: fixture.now.addingTimeInterval(36_000)))
        fixture.controller.connect()
        #expect(fixture.requests.contains(.resume))
        #expect(fixture.authentication.starts == 0)
    }

    @Test func wakingAfterExpiryWaitsForTheTransportToCloseThenSignsInWithoutALogout() {
        let fixture = ControllerFixture()
        fixture.helper.transport = .connected(TransportID(startedAt: Date(timeIntervalSince1970: 0)))
        fixture.helper.session = .ended(SessionTimes(startedAt: Date(timeIntervalSince1970: 0), expiresAt: Date(timeIntervalSince1970: 9999)))
        fixture.initial.desired = true
        fixture.controller.setSleeping(true)
        fixture.controller.networkChanged(true)
        fixture.controller.setSleeping(false)
        fixture.advance(2)
        #expect(!fixture.requests.contains(.stop))
        #expect(!fixture.requests.contains(.resume))
        #expect(fixture.authentication.starts == 0)
        fixture.helper.transport = .stopped
        fixture.advance(2)
        #expect(fixture.authentication.starts == 1)
        #expect(!fixture.requests.contains(.stop))
        #expect(fixture.controller.settings.desired)
    }

    /// Past expiry, a silent tunnel is closed like any silent tunnel. Its ended session is not logged out.
    @Test func kaistSilenceAfterExpiryClosesTheTransportWithoutALogout() {
        let fixture = ControllerFixture()
        fixture.kaistAnswers = [14, nil, nil]
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        fixture.helper.endSession()
        fixture.advance(36_010)
        fixture.measure()
        fixture.measure()
        #expect(fixture.requests.filter { $0 == .resume }.count == 1)
        #expect(!fixture.requests.contains(.stop))
    }

    @Test func cleanupFailureBlocksSignInButStillRecordsTheLogout() throws {
        let fixture = ControllerFixture()
        fixture.adoptConnectedSession()
        fixture.delayedLogout = true
        fixture.controller.renewSession(try #require(fixture.controller.display.renewableSession))
        #expect(fixture.requests.contains(.stop))
        fixture.helper.transport = .stopped
        fixture.helper.lastStop = StopEvidence(transport: nil, logout: LogoutResult(.succeeded))
        fixture.helper.network = .failed(.unclassified)
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.authentication.starts == 0)
        #expect(fixture.activityChanges.contains {
            if case .logout(_, let result) = $0 { return result.outcome == .succeeded }
            return false
        })
    }

    @Test func accountFailurePausesWithoutClearingIntentOrAutomaticallyRetrying() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "error", "kind": "account", "reason": "rejected"])
        fixture.advance(30)
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.problem?.fix == .account)
        #expect(fixture.saved.desired)
        #expect(fixture.authentication.starts == 1)
    }

    @Test func failedSignInAfterSMSPausesAcrossNetworkChangesButCanBeRetriedImmediately() throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "requesting-code"])
        fixture.authentication.event?(["event": "error", "kind": "network", "reason": "unreachable"])
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.actions.contains(.retryNow))
        fixture.controller.networkChanged(false)
        fixture.controller.networkChanged(true)
        fixture.advance(60)
        #expect(fixture.authentication.starts == 1)
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.problem == .signIn(.serviceUnreachable(httpStatus: nil, afterSMS: true)))
        // User retries are never held behind an hourly quota, even after repeated failures.
        for _ in 0..<4 {
            fixture.controller.retryNow()
            fixture.authentication.event?(["event": "requesting-code"])
            fixture.authentication.event?(["event": "error", "kind": "network", "reason": "unreachable"])
        }
        #expect(fixture.authentication.starts == 5)
        #expect(fixture.controller.display.actions.contains(.retryNow))
        // A later attempt's reply to its code request is saved on the problem's open Activity row.
        fixture.controller.retryNow()
        fixture.authentication.event?(["event": "requesting-code"])
        fixture.authentication.event?(["event": "code-requested", "delivery": "sms",
                                       "reply": ["http_status": 200, "json": false, "length": 5, "shape": NSNull()]])
        let added = fixture.activityChanges.compactMap { change -> UUID? in
            if case .add(let entry) = change { return entry.id }
            return nil
        }
        let row = try #require(added.first)
        let reply = try #require(CodeRequestReply(worker: ["http_status": 200, "json": false, "length": 5]))
        #expect(added.count == 1)
        #expect(fixture.activityChanges.last == .codeRequest(row, reply))
    }

    @Test(arguments: ["sleep", "network"])
    func disruptionAfterSMSRequiresANewExplicitAttempt(change: String) {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "requesting-code"])
        if change == "sleep" { fixture.controller.setSleeping(true); fixture.controller.setSleeping(false) }
        else { fixture.controller.networkChanged(false); fixture.controller.networkChanged(true) }
        fixture.controller.networkChanged(true)
        fixture.advance(60)
        #expect(fixture.authentication.starts == 1)
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.actions.contains(.retryNow))
    }

    /// The real `status --json` output decodes as `StatusReport`, with exactly the declared fields, every link,
    /// the renewal time and the measured delay.
    @Test func statusReportsEveryLinkAndItsRenewalInTheDeclaredFormat() throws {
        let fixture = ControllerFixture()
        fixture.kaistAnswers = [14]
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        let bytes = fixture.controller.handle(["operation": "status"]).encoded()
        let report = try StatusReport.decode(bytes)
        #expect(report == fixture.controller.status())
        #expect(report.format == FormatVersion(major: 1, minor: 1))
        #expect(report.mover == "settled")
        #expect(report.connection == .connected)
        #expect(report.path.count == 6 && report.path.values.allSatisfy { $0 == "ok" })
        #expect(report.statistics.kaistDelayMs == 14)
        #expect(report.tunnel.renewsAt == fixture.now.addingTimeInterval(36_000 - 2))
        let json = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        #expect(json["format"] as? String == "1.1")
        #expect(json["connection"] as? String == "connected")
        #expect(json["fix"] is NSNull)
        #expect(json["deadline"] is NSNull)
        #expect(Set(json.keys) == ["format", "version", "requested", "connection", "mover", "build", "message", "fix", "deadline",
                                   "path", "tunnel", "statistics"])
        #expect(Set((json["build"] as? [String: Any] ?? [:]).keys) == ["app", "helper", "openconnect"])
        #expect(Set((json["tunnel"] as? [String: Any] ?? [:]).keys)
            == ["interface", "address", "routes", "connected_at", "renews_at", "session_started_at"])
        let statistics = try #require(json["statistics"] as? [String: Any])
        #expect(statistics["received_bytes"] as? Int == 2048 && statistics["sent_bytes"] as? Int == 1024)
        #expect(Set(statistics.keys).subtracting(["received_bytes", "sent_bytes"]) == ["interruptions_today", "longest_gap_today_seconds", "monitoring_since",
                                         "automatic_recoveries", "recoveries_needing_attention", "expiry_renewals",
                                         "requested_renewals", "first_connected_at", "vpn_check", "network_check",
                                         "kaist_delay_ms", "internet_delay_ms"])
        #expect(Set((statistics["vpn_check"] as? [String: Any] ?? [:]).keys)
            == ["samples_last_hour", "answered_last_hour", "fresh", "interpretation", "checked_at", "median_ms_last_hour"])
    }

    @Test func oneLostKAISTReplyChangesNothingAndTwoInARowRebuildTheTunnel() {
        let fixture = ControllerFixture()
        fixture.kaistAnswers = [14, nil, 12, nil, nil]
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        let recorded = fixture.activityChanges.count
        fixture.measure()
        #expect(fixture.controller.display.connection == .connected)
        #expect(fixture.controller.display.links[.kaist] != false)
        #expect(fixture.activityChanges.count == recorded)
        fixture.measure()
        #expect(fixture.controller.display.connection == .connected)
        fixture.measure()
        #expect(!fixture.requests.contains(.resume))
        fixture.measure()
        #expect(fixture.requests.filter { $0 == .resume }.count == 1)
    }

    @Test func aTunnelThatHasNotAnsweredYetKeepsCheckingAndIsRebuiltAfterTheSecondSilence() {
        let fixture = ControllerFixture()
        fixture.kaistAnswers = [nil, nil]
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connecting)
        #expect(fixture.controller.display.links[.kaist] == nil)
        fixture.measure()
        #expect(fixture.requests.filter { $0 == .resume }.count == 1)
    }

    @Test func aHelperThatMissesStatusDeadlinesIsReportedOnlyAfterThirtySeconds() {
        let fixture = ControllerFixture()
        fixture.kaistAnswers = [10, 11]
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
        var unanswered = 0
        fixture.helperBackend = { request in
            guard request == .status, unanswered > 0 else { return .status(fixture.helper) }
            unanswered -= 1
            return .unanswered
        }
        unanswered = 2
        fixture.advance(10)
        fixture.advance(10)
        #expect(fixture.controller.display.connection == .connected)
        fixture.advance(10)
        unanswered = 3
        fixture.advance(10)
        fixture.advance(10)
        #expect(fixture.controller.display.connection == .connected)
        fixture.advance(10)
        #expect(fixture.controller.display.mover == .appOrPerson(.helper))
        #expect(fixture.controller.display.title == "Helper stopped")
        #expect(fixture.controller.display.problem?.fix == .restartHelper)
        #expect(Fix.restartHelper.title == "Restart Helper…" && Fix.restartHelper.rawValue == "repair-helper")
        // Nothing that needs the helper is offered while it is silent, and quitting still names what is held.
        #expect(fixture.controller.display.end == nil)
        #expect(!fixture.controller.display.actions.contains(.connect))
        #expect(fixture.controller.display.renewableSession == nil)
        #expect(fixture.controller.display.actions.contains(.retryNow))
        #expect(fixture.controller.display.quit == .disconnects)
        fixture.advance(10)
        #expect(fixture.controller.display.connection == .connected)
    }

    @Test func losingNetworkCannotBeOverriddenByAHeartbeatOrLateProbe() {
        let fixture = ControllerFixture()
        fixture.deferredProbes = true
        fixture.controller.connect()
        fixture.deliverSession()
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connecting)
        fixture.controller.networkChanged(false)
        fixture.advance(10)
        fixture.probeReplies[0](.answer(12))
        #expect(fixture.controller.display.connection == .waiting)
        #expect(fixture.controller.display.problem?.link == .network)
        #expect(fixture.controller.display.links[.kaist] != true)
    }

    @Test func changingAccountsDiscardsAStoppedPreviousSession() throws {
        let fixture = ControllerFixture()
        fixture.helper.session = .held(SessionTimes(startedAt: fixture.now, expiresAt: fixture.now.addingTimeInterval(36_000)))
        fixture.initial.desired = true
        try fixture.controller.updateAccount(username: "new-account", realm: "KAIST Members")
        #expect(fixture.requests.first == .stop)
        #expect(!fixture.requests.contains(.resume))
        #expect(fixture.authentication.starts == 1)
    }

    @Test func quitMustWaitForStopConfirmationEvenWhenStartHasNotReplied() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deferredHelpers = true
        fixture.deliverSession()
        var confirmedBeforeSendingStop = false
        fixture.controller.changed = {
            if !fixture.requests.contains(.stop) { confirmedBeforeSendingStop = fixture.controller.disconnectConfirmed }
        }
        fixture.controller.disconnect()
        #expect(!confirmedBeforeSendingStop)
        #expect(!fixture.controller.disconnectConfirmed)
        let start = fixture.helperReplies[0]
        start.2(start.1)
        #expect(!fixture.controller.disconnectConfirmed)
        let stop = fixture.helperReplies[1]
        stop.2(stop.1)
        #expect(fixture.controller.disconnectConfirmed)
        #expect(fixture.controller.display.end == nil)
    }

    @Test func failedStopAndCleanupNeverConfirmDisconnection() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.deferredHelpers = true
        fixture.controller.disconnect()
        let reply = fixture.helperReplies.last!
        reply.2(.refused(.operationFailed))
        #expect(!fixture.controller.disconnectConfirmed)
        fixture.deferredHelpers = false
        fixture.helper.network = .failed(.unclassified)
        fixture.controller.refresh()
        #expect(!fixture.controller.disconnectConfirmed)
    }

    @Test func incompatibleHelperDoesNotTriggerSignIn() {
        let fixture = ControllerFixture()
        fixture.incompatibleHelper = FormatVersion(major: 999, minor: 0)
        fixture.controller.connect()
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.problem?.fix == .reinstall)
        #expect(fixture.authentication.starts == 0)
        fixture.deferredHelpers = true
        fixture.controller.disconnect()
        fixture.helperReplies.last?.2(.incompatible(found: FormatVersion(major: 999, minor: 0)))
        #expect(!fixture.controller.disconnectConfirmed)
        #expect(fixture.controller.display.problem?.fix == .reinstall)
    }

    @Test func sleepDiscardsPathResultsAndWakeResumesRequestedWork() {
        let fixture = ControllerFixture()
        fixture.controller.networkChanged(true)
        fixture.deferredPaths = true
        fixture.controller.connect()
        fixture.controller.setSleeping(true)
        fixture.pathReplies[0](PathReport(network: fixture.network, internet: fixture.internet, server: fixture.server))
        #expect(fixture.authentication.starts == 0)
        fixture.deferredPaths = false
        fixture.controller.setSleeping(false)
        fixture.advance(2)
        #expect(fixture.authentication.starts == 1)
    }


    /// A worker result that arrives after its sign-in ended cannot restore a confirmation, start a tunnel or
    /// connect: after Disconnect, after Disconnect and a new Connect, after a lost network, or during sleep.
    @Test(arguments: ["disconnect", "reconnect", "network", "sleep"])
    func lateResultsOfAnEndedSignInChangeNothing(change: String) {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        let oldEvent = fixture.authentication.event
        let replacement: [String: Any] = ["event": "replacement", "expires_at": fixture.now.addingTimeInterval(120).timeIntervalSince1970]
        oldEvent?(replacement)
        switch change {
        case "disconnect": fixture.controller.disconnect()
        case "reconnect":
            fixture.controller.disconnect()
            fixture.controller.connect()
        case "network": fixture.controller.networkChanged(false)
        default: fixture.controller.setSleeping(true)
        }
        oldEvent?(replacement)
        oldEvent?(fixture.sessionEvent())
        fixture.confirmReplacement()
        #expect(fixture.authentication.confirmations == 0)
        #expect(fixture.controller.display.deadline == nil)
        #expect(fixture.requests.starts == 0)
        switch change {
        case "disconnect":
            fixture.controller.networkChanged(false)
            fixture.controller.networkChanged(true)
            fixture.controller.refresh()
            #expect(!fixture.saved.desired)
            #expect(fixture.controller.display.connection == .off)
            #expect(fixture.requests.starts == 0)
        case "reconnect":
            // The new sign-in's own session still connects.
            fixture.deliverSession()
            #expect(fixture.requests.starts == 1)
        default:
            break
        }
    }

    /// Save of the same account and Allow Keychain Access while a typed code is awaited neither cancel
    /// the sign-in nor start another one, and the code prompt stays the one the person sees.
    @Test(arguments: ["save", "allow"])
    func savingTheAccountDuringAnSMSRequestStartsNoSignIn(control: String) throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "requesting-code"])
        fixture.authentication.event?(["event": "code", "automatic": false,
                                       "deadline": fixture.now.addingTimeInterval(300).timeIntervalSince1970])
        let before = fixture.controller.display
        let prompt = try #require(before.codePrompt)
        let cancellations = fixture.authentication.cancellations
        if control == "save" {
            try fixture.controller.updateAccount(username: "synthetic", realm: "KAIST Members", savedPassword: "again")
        } else {
            let checks = SetupChecks(password: { _ in .readable }, messages: { $0(.read(lastText: nil)) },
                                     notifications: { $0(.enabled) })
            let model = SetupModel(controller: fixture.controller, checks: checks, allowAccess: { _, _ in (.lasting, "synthetic") },
                                   handOff: .none)
            model.allowKeychainAccess()
        }
        #expect(fixture.authentication.starts == 1)
        #expect(fixture.authentication.cancellations == cancellations)
        #expect(fixture.controller.display.codePrompt == prompt)
        #expect(fixture.controller.display.problem == .signIn(.codeNeeded(unreadable: nil)))
        #expect(fixture.controller.display.deadline == before.deadline)
    }

    /// Save of another account during an outstanding SMS request is refused with its reason.
    @Test func anotherAccountDuringAnSMSRequestIsRefused() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "code", "automatic": false,
                                       "deadline": fixture.now.addingTimeInterval(300).timeIntervalSince1970])
        do {
            try fixture.controller.updateAccount(username: "other", realm: "KAIST Members", savedPassword: "synthetic")
            Issue.record("Another account was saved during an outstanding SMS request")
        } catch {
            #expect(error.localizedDescription == fixture.controller.display.accountChangeRefusal)
            #expect(error.localizedDescription.hasSuffix("or choose Cancel Sign-in first."))
        }
        #expect(fixture.saved.username == "synthetic")
        #expect(fixture.controller.settings.username == "synthetic")
        #expect(fixture.authentication.starts == 1)
        #expect(!fixture.requests.contains(.stop))
        #expect(fixture.controller.display.codePrompt != nil)
    }

    /// A sign-in that failed after its SMS request stays paused, and visible, while the Mac is offline.
    @Test func aPauseAfterAnSMSRequestStaysVisibleOffline() {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "requesting-code"])
        fixture.authentication.event?(["event": "error", "kind": "network", "reason": "unreachable"])
        fixture.controller.networkChanged(false)
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.problem == .signIn(.serviceUnreachable(httpStatus: nil, afterSMS: true)))
        #expect(fixture.controller.display.actions.contains(.retryNow))
    }

    /// One code deadline, the attempt's end, for automatic reading and manual entry. When it passes,
    /// the sign-in pauses with Retry Now. It says that no KVPN text reached this Mac when Messages was read,
    /// and that no code was entered when Automatic SMS is off. Activity keeps KAIST's reply to the request.
    @Test(arguments: [false, true])
    func theCodeDeadlinePausesWithTheNoTextProblem(automatic: Bool) throws {
        let fixture = ControllerFixture()
        fixture.controller.connect()
        fixture.authentication.event?(["event": "requesting-code"])
        fixture.authentication.event?(["event": "code-requested", "delivery": "sms",
                                       "reply": ["http_status": 200, "json": false, "length": 0, "shape": NSNull()]])
        fixture.authentication.event?(["event": "code", "automatic": automatic,
                                       "deadline": fixture.now.addingTimeInterval(300).timeIntervalSince1970])
        fixture.advance(299)
        #expect(fixture.controller.display.problem != .signIn(.codeTimedOut(unreadable: nil)))
        fixture.advance(1)
        #expect(fixture.controller.display.connection == .actionRequired)
        #expect(fixture.controller.display.problem == .signIn(automatic ? .codeTimedOut(unreadable: nil) : .codeNotEntered))
        #expect(fixture.controller.display.actions.contains(.retryNow))
        #expect(fixture.authentication.cancellations == 1)
        #expect(fixture.authentication.starts == 1)
        let database = try ActivityDatabase(path: ":memory:", now: fixture.now)
        for change in fixture.activityChanges { try database.record(change, at: fixture.now) }
        let page = try database.page(since: fixture.now.addingTimeInterval(-400), through: fixture.now, filter: .problems,
                                     index: 0)
        #expect(page.entries.map(\.codeRequest?.summary) == ["HTTP 200 · not JSON, 0 characters"])
    }
}
