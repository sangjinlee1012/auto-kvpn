// Important connection events, grouped from observed controller state without saving diagnostic text.
import Foundation

/// The stored cause of an Activity entry. Produced only by `Problem.activityCause`. Saved rows keep these names.
enum ActivityCause: String, Codable {
    case network
    case internet
    case server
    case signIn
    case tunnel
    case kaist
    case interruption
    case portal
    case account
    case otherSession
    case installation

    var title: String {
        switch self {
        case .network: return "Local network problem"
        case .internet: return "Internet check failed"
        case .server: return "KVPN server did not answer"
        case .signIn: return "Sign-in problem"
        case .tunnel: return "Tunnel problem"
        case .kaist: return "KAIST check failed"
        case .interruption: return "Connection interrupted"
        case .portal: return "Network sign-in required"
        case .account: return "Account needs attention"
        case .otherSession: return "Another KVPN session was active"
        case .installation: return "System helper needs attention"
        }
    }
}

/// How an Activity entry ended, or that it has not. Saved rows keep these names.
enum ActivityOutcome: String {
    case waiting
    case connected
    case automaticRecovery
    case recoveryAfterAction
    case ended
    case unknown
    case unknownAfterAction
    case renewed
    case renewalNeedsAction
    case renewedAfterAction

    var title: String {
        switch self {
        case .waiting: return "Still waiting"
        case .connected: return "Connected"
        case .automaticRecovery: return "Recovered automatically"
        case .recoveryAfterAction: return "Recovered after your action"
        case .ended: return "Connection request ended"
        case .unknown: return "Outcome unknown"
        case .unknownAfterAction: return "Outcome unknown · Your action was needed"
        case .renewed: return "Connected after renewal"
        case .renewalNeedsAction: return "Renewal needs your action"
        case .renewedAfterAction: return "Connected after your action"
        }
    }
}

/// Why a renewal began: the session reached its expiry, or the person chose Renew Session….
enum RenewalTrigger: String, Codable {
    case scheduled
    case requested

    var title: String {
        switch self {
        case .scheduled: return "Scheduled session renewal"
        case .requested: return "Requested session renewal"
        }
    }
}

/// Each stage retains its first observation. Verification time is the activity entry's completion time.
enum RenewalMilestone: String, Codable, CaseIterable {
    case credentialsReady
    case previousSessionStopped
    case signInStarted
    case smsRequested
    case sessionAccepted
    case tunnelConfigured

    var title: String {
        switch self {
        case .credentialsReady: return "Credentials ready"
        case .previousSessionStopped: return "Previous session stopped"
        case .signInStarted: return "Sign-in started"
        case .smsRequested: return "SMS request began"
        case .sessionAccepted: return "Sign-in session accepted"
        case .tunnelConfigured: return "Tunnel configured"
        }
    }
}

/// Fixed observations at the controller boundary. Raw worker and helper messages stay out of the store. Produced
/// from `Problem.renewalIssue`. Saved rows keep these names.
enum RenewalIssue: Equatable, Codable {
    /// The stored SMS reason. `ambiguous` (codes from several senders) is never written, and stays readable because
    /// saved rows keep their names.
    enum SMSReason: String, Codable {
        case permission
        case noMessages = "no-messages"
        case noSender = "no-sender"
        case ambiguous
        case database

        var title: String {
            switch self {
            case .permission: return "Messages access denied"
            case .noMessages: return "No forwarded messages"
            case .noSender: return "KVPN sender not found"
            case .ambiguous: return "KVPN sender ambiguous"
            case .database: return "Messages database unavailable"
            }
        }
    }

    case path(ActivityCause)
    case credentialsUnavailable(keychainStatus: Int32?)
    case helperUnavailable
    case helperIncompatible
    case networkConfiguration
    case signInStartFailed
    case signInNetwork
    case signInAccount
    case codeRequestRefused
    case signInCode(SMSReason?)
    case signInSession
    case signInVerification
    case signInSecurity
    case signInProtocol
    case signInUnexpected
    case signInTimeout
    case signInEnded
    case signInInterrupted
    case verificationCodeRequired(SMSReason?)
    case replacementConfirmation
    case confirmationExpired
    case confirmationInterrupted
    case invalidSession
    case expiredSession
    case tunnelStart
    case kaistUnanswered

    var title: String {
        switch self {
        case .path(let cause): return cause.title
        case .credentialsUnavailable(let code):
            guard let code else { return "Credentials unavailable" }
            return "Credentials unavailable (Keychain error \(code))"
        case .helperUnavailable: return "System helper did not answer"
        case .helperIncompatible: return "System helper incompatible"
        case .networkConfiguration: return "Tunnel network setup or cleanup failed"
        case .signInStartFailed: return "Could not start sign-in"
        case .signInNetwork: return "Sign-in service did not answer"
        case .signInAccount: return "Sign-in reported an account error"
        case .codeRequestRefused: return "KAIST refused the SMS code request"
        case .signInCode(let reason):
            return "SMS verification timed out" + (reason.map { " (\($0.title))" } ?? "")
        case .signInSession: return "Sign-in reported a session conflict"
        case .signInVerification: return "Verification code was rejected or absent"
        case .signInSecurity: return "Sign-in security check failed"
        case .signInProtocol: return "Sign-in response was not recognized"
        case .signInUnexpected: return "Unexpected sign-in error"
        case .signInTimeout: return "Sign-in timed out"
        case .signInEnded: return "Sign-in ended without a session"
        case .signInInterrupted: return "Sign-in interrupted"
        case .verificationCodeRequired(let reason):
            return "Manual verification code needed" + (reason.map { " (\($0.title))" } ?? "")
        case .replacementConfirmation: return "Other-session confirmation needed"
        case .confirmationExpired: return "Other-session confirmation expired"
        case .confirmationInterrupted: return "Other-session confirmation interrupted"
        case .invalidSession: return "Invalid session from sign-in"
        case .expiredSession: return "New session expired before tunnel start"
        case .tunnelStart: return "System helper could not start the tunnel"
        case .kaistUnanswered: return "KAIST check failed"
        }
    }
}

/// What one renewal met, saved with its Activity entry: its stages, its transport stop, its first and latest
/// issues and the helper's network failures (PRG-7).
struct RenewalEvidence: Codable, Equatable {
    struct Observation: Equatable, Codable {
        let issue: RenewalIssue
        let time: Date
    }

    let trigger: RenewalTrigger
    let build: String
    private(set) var milestones: [RenewalMilestone: Date] = [:]
    var transportStop: TransportStop?
    /// Distinct fixed failure codes, bounded by the NetworkFailure cases, in first-observed order.
    var networkFailures: [NetworkFailure]?
    private(set) var firstIssue: Observation?
    private(set) var latestIssue: Observation?

    init(trigger: RenewalTrigger, build: String) {
        self.trigger = trigger
        self.build = String(build.prefix(64))
    }

    mutating func note(_ milestone: RenewalMilestone, at time: Date) -> Bool {
        guard milestones[milestone] == nil else { return false }
        milestones[milestone] = time
        return true
    }

    /// Keep first and most recent distinct observations and avoid writes for repeated identical checks.
    mutating func note(_ issue: RenewalIssue, at time: Date) -> Bool {
        guard latestIssue?.issue != issue else { return false }
        let observation = Observation(issue: issue, time: time)
        if firstIssue == nil { firstIssue = observation }
        latestIssue = observation
        return true
    }
}

/// One saved Activity entry: a problem from its first cause to its outcome, or a renewal.
struct ActivityEntry: Identifiable, Equatable {
    let id: UUID
    let startedAt: Date
    let cause: ActivityCause?
    let outcome: ActivityOutcome
    /// Awake time for recoveries. Elapsed time from start to verification for renewals.
    let recoverySeconds: TimeInterval?
    var logout: LogoutResult? = nil
    /// The instant a recovery or renewal was verified.
    var completedAt: Date? = nil
    var renewalEvidence: RenewalEvidence? = nil
    /// KAIST's reply to the code request of the sign-in this row records (SGN-10).
    var codeRequest: CodeRequestReply? = nil

    var title: String { cause?.title ?? (renewalEvidence?.trigger ?? .scheduled).title }

    var result: String {
        var summary = outcome.title
        if let recoverySeconds { summary += " in \(ReadingFormat.duration(recoverySeconds))" }
        if let logout { summary += " · \(logout.title)" }
        return summary
    }
}

/// One change of the saved Activity record, which the store applies in order.
enum ActivityChange: Equatable {
    case add(ActivityEntry)
    case finish(UUID, ActivityOutcome, TimeInterval?, completedAt: Date? = nil)
    case logout(UUID, LogoutResult)
    case renewalNeedsAction(UUID)
    case renewalEvidence(UUID, RenewalEvidence)
    /// KAIST's reply to a code request, saved on a problem or renewal row (SGN-10).
    case codeRequest(UUID, CodeRequestReply)
}

/// A problem is one entry from first observed cause to terminal outcome, across retries and sleep.
struct ActivityTracker {
    private var pending: UUID?
    /// The code-request reply saved on the pending entry, so that one reply is written once.
    private var savedReply: CodeRequestReply?
    var hasPendingProblem: Bool { pending != nil }

    mutating func endRequest() -> ActivityChange? {
        guard let id = pending else { return nil }
        pending = nil
        savedReply = nil
        return .finish(id, .ended, nil)
    }

    /// `codeRequest` is KAIST's reply to the code request of the current or last failed sign-in, which the
    /// pending entry keeps (SGN-10).
    mutating func observe(at now: Date, requested: Bool, awake: Bool, connected: Bool, cause: ActivityCause?,
                          recovery: RecoveryEvent?, codeRequest: CodeRequestReply? = nil) -> [ActivityChange] {
        guard requested else { return endRequest().map { [$0] } ?? [] }
        guard awake else { return [] }
        if !connected {
            if let id = pending {
                guard let codeRequest, codeRequest != savedReply else { return [] }
                savedReply = codeRequest
                return [.codeRequest(id, codeRequest)]
            }
            guard let cause else { return [] }
            let id = UUID()
            pending = id
            savedReply = codeRequest
            return [.add(ActivityEntry(id: id, startedAt: now, cause: cause, outcome: .waiting, recoverySeconds: nil,
                                       codeRequest: codeRequest))]
        }

        var changes: [ActivityChange] = []
        if let recovery {
            let outcome: ActivityOutcome = recovery.neededAttention ? .recoveryAfterAction : .automaticRecovery
            if let id = pending {
                changes.append(.finish(id, outcome, recovery.seconds, completedAt: recovery.completedAt))
            } else {
                changes.append(.add(ActivityEntry(id: UUID(), startedAt: recovery.startedAt, cause: .interruption,
                                                  outcome: outcome, recoverySeconds: recovery.seconds,
                                                  completedAt: recovery.completedAt)))
            }
        } else if let id = pending {
            changes.append(.finish(id, .connected, nil))
        }
        pending = nil
        savedReply = nil
        return changes
    }
}
