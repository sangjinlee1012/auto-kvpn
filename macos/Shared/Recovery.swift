// Pure recovery policy. Requested connection survives failures and sleep.
import Foundation

/// The delays between automatic retries: 2, 5, 10, 20, then 30 s, from the start again after a network change
/// (REC-3).
struct RecoveryPolicy: Equatable {
    private(set) var failures = 0

    mutating func delayAfterFailure() -> TimeInterval {
        let delays: [TimeInterval] = [2, 5, 10, 20, 30]
        let delay = delays[min(failures, delays.count - 1)]
        failures = min(failures + 1, delays.count)
        return delay
    }

    mutating func networkChanged() { failures = 0 }
}

/// Fixed, secret-free network outcomes shared by the helper and controller. Their sentences are in Problem.swift.
/// Unknown outcomes remain explicit failures instead of being guessed to be retryable.
enum NetworkFailure: String, Error, Codable {
    case ownershipUnreadable
    case journalUnavailable
    case cleanupPending
    case routeObservationFailed
    case routeConflict
    case routeInstallFailed
    case interfaceUnavailable
    case dnsUnavailable
    case hookFailed
    case unsupportedConfiguration
    case runtimeUnavailable
    case unclassified

    var retryable: Bool {
        switch self {
        case .ownershipUnreadable, .routeConflict, .unsupportedConfiguration, .runtimeUnavailable, .unclassified: return false
        default: return true
        }
    }
}
