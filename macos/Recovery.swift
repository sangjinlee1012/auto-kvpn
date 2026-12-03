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
