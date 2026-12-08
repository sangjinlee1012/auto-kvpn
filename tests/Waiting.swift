// Waiting for what real child processes, sockets and timers do. A test waits for the event, not for a time, so a
// slow or loaded Mac changes how long a test takes, never its result.
import Foundation

/// The longest a test waits for an event of a real process, socket or timer, in seconds. It only ends a hung test:
/// on time each event takes milliseconds to a few seconds, the longest bound in the code under test is the helper's
/// eight-second shutdown, and the runner may be a three-CPU machine running the whole suite at once. The check after
/// the wait decides the result.
let eventDeadline: TimeInterval = 30

/// Whether `condition` holds within `eventDeadline`, asked every 5 ms. The wait suspends instead of sleeping, so it
/// holds no thread of the test runner's pool, which other tests share.
func eventually(_ condition: () throws -> Bool) async throws -> Bool {
    let deadline = Date().addingTimeInterval(eventDeadline)
    while try !condition() {
        guard Date() < deadline else { return false }
        try await Task.sleep(nanoseconds: 5_000_000)
    }
    return true
}

/// A flag set on one thread and read on another.
final class Signal: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false

    func raise() {
        lock.lock()
        raised = true
        lock.unlock()
    }

    var isRaised: Bool {
        lock.lock()
        defer { lock.unlock() }
        return raised
    }
}
