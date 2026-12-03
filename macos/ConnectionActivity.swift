// Important connection events, grouped from observed controller state without saving diagnostic text.
import Foundation

enum ActivityCause: String {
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

    init(_ finding: Finding) {
        switch finding.fix {
        case .signInPage: self = .portal
        case .account: self = .account
        case .replaceSession, .restartReplacement: self = .otherSession
        case .repairHelper, .reinstall: self = .installation
        default:
            switch finding.link {
            case .network: self = .network
            case .internet: self = .internet
            case .server: self = .server
            case .signIn: self = .signIn
            case .tunnel: self = .tunnel
            case .kaist: self = .kaist
            }
        }
    }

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

enum ActivityOutcome: String {
    case waiting
    case connected
    case automaticRecovery
    case recoveryAfterAction
    case ended
    case unknown
    case renewed

    var title: String {
        switch self {
        case .waiting: return "Still waiting"
        case .connected: return "Connected"
        case .automaticRecovery: return "Recovered automatically"
        case .recoveryAfterAction: return "Recovered after action"
        case .ended: return "Connection request ended"
        case .unknown: return "Outcome unknown"
        case .renewed: return "Connected after renewal"
        }
    }
}

struct ActivityEntry: Identifiable {
    let id: UUID
    let startedAt: Date
    let cause: ActivityCause?
    let outcome: ActivityOutcome
    /// Excludes known sleep. Available only for verified recoveries.
    let recoverySeconds: TimeInterval?

    var title: String { cause?.title ?? "Session renewed" }

    var result: String {
        guard let recoverySeconds else { return outcome.title }
        return "\(outcome.title) in \(ReadingFormat.duration(recoverySeconds))"
    }
}

enum ActivityChange {
    case add(ActivityEntry)
    case finish(UUID, ActivityOutcome, TimeInterval?)
}

/// A problem is one entry from first observed cause to terminal outcome, across retries and sleep.
struct ActivityTracker {
    private var pending: UUID?

    mutating func endRequest() -> ActivityChange? {
        guard let id = pending else { return nil }
        pending = nil
        return .finish(id, .ended, nil)
    }

    mutating func observe(at now: Date, requested: Bool, awake: Bool, connected: Bool, cause: ActivityCause?,
                          recovery: RecoveryEvent?, renewed: Bool) -> [ActivityChange] {
        guard requested else { return endRequest().map { [$0] } ?? [] }
        guard awake else { return [] }
        if !connected {
            guard pending == nil, let cause else { return [] }
            let id = UUID()
            pending = id
            return [.add(ActivityEntry(id: id, startedAt: now, cause: cause, outcome: .waiting, recoverySeconds: nil))]
        }

        var changes: [ActivityChange] = []
        if let recovery {
            let outcome: ActivityOutcome = recovery.neededAttention ? .recoveryAfterAction : .automaticRecovery
            if let id = pending {
                changes.append(.finish(id, outcome, recovery.seconds))
            } else if !renewed {
                changes.append(.add(ActivityEntry(id: UUID(), startedAt: recovery.startedAt, cause: .interruption,
                                                  outcome: outcome, recoverySeconds: recovery.seconds)))
            }
        } else if let id = pending {
            changes.append(.finish(id, .connected, nil))
        }
        pending = nil
        if renewed {
            changes.append(.add(ActivityEntry(id: UUID(), startedAt: now, cause: nil, outcome: .renewed, recoverySeconds: nil)))
        }
        return changes
    }
}
