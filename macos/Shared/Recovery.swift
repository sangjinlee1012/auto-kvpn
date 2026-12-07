// Pure recovery policy. Requested connection survives failures and sleep.
import Foundation

struct RecoveryPolicy {
    private(set) var failures = 0

    mutating func delayAfterFailure() -> TimeInterval {
        let delays: [TimeInterval] = [2, 5, 10, 20, 30]
        let delay = delays[min(failures, delays.count - 1)]
        failures = min(failures + 1, delays.count)
        return delay
    }

    mutating func networkChanged() { failures = 0 }
}

/// Fixed, secret-free network outcomes shared by the helper and controller.
/// Unknown outcomes remain explicit failures instead of being guessed to be retryable.
enum NetworkFailure: String, Error, LocalizedError, Codable {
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

    var errorDescription: String? {
        switch self {
        case .ownershipUnreadable:
            return "Saved VPN route ownership is unreadable. It has been preserved. Restart this Mac to clear temporary routes before connecting again."
        case .journalUnavailable:
            return "VPN route ownership could not be saved. Auto KVPN retries cleanup. Check free disk space if this continues."
        case .cleanupPending:
            return "Previous VPN routes or DNS could not be removed yet. Auto KVPN retries cleanup before continuing."
        case .routeObservationFailed:
            return "macOS did not return a readable routing table. Auto KVPN retries without discarding route ownership."
        case .routeConflict:
            return "A required VPN route already exists. Disconnect other VPN clients, then choose Retry Now."
        case .routeInstallFailed:
            return "A VPN route could not be installed. Auto KVPN retries automatically."
        case .interfaceUnavailable:
            return "The VPN interface could not be configured. Auto KVPN rebuilds the tunnel automatically."
        case .dnsUnavailable:
            return "Temporary VPN DNS could not be configured. Auto KVPN retries automatically."
        case .hookFailed:
            return "The VPN network hook failed. Auto KVPN cleans up and rebuilds the tunnel automatically."
        case .unsupportedConfiguration:
            return "KVPN supplied an unsupported network configuration. Choose Retry Now to try again. If it repeats, report the failure or use Ivanti."
        case .runtimeUnavailable:
            return "The installed VPN runtime could not be launched. Run the installer to repair the app and helper, then choose Retry Now."
        case .unclassified:
            return "The VPN network operation failed without a recognized diagnosis. Choose Retry Now. If it repeats, report the failure with Activity and the installed version."
        }
    }
}
