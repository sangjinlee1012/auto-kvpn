// Helper states and requests that tests across the suite build: a stopped or connected helper status, a
// synthetic session grant, and a real `Helper` answered in process. No socket, route or transport is used.
import Foundation
@testable import KVPNCore

extension HelperStatus {
    /// A helper with no transport, no session and clean network settings.
    static let stopped = HelperStatus(protocol: FormatVersions.helperProtocol, build: HelperBuild(version: "test", openConnect: "test"),
                                      transport: .stopped, tunnel: nil, session: .none, network: .clean,
                                      lastStop: nil, hook: nil)

    /// A configured split tunnel on utun7 whose session started with its transport.
    static func connected(startedAt: Date, expiresAt: Date) -> HelperStatus {
        var status = stopped
        status.transport = .connected(TransportID(startedAt: startedAt))
        status.tunnel = TunnelNetwork(interface: "utun7", address: "10.1.2.3", dns: ["192.0.2.53"], routes: .split)
        status.session = .held(SessionTimes(startedAt: startedAt, expiresAt: expiresAt))
        return status
    }

    /// KAIST rejected the cookie or it reached its expiry. The times stay.
    mutating func endSession() {
        if let times = session.times { session = .ended(times) }
    }
}

extension SessionStatus {
    var isHeld: Bool {
        if case .held = self { return true }
        return false
    }
}

extension NetworkCondition {
    var isCleanupPending: Bool {
        if case .cleanupPending = self { return true }
        return false
    }
}

extension TransportPhase {
    /// The phase's name on the wire.
    var name: String {
        switch self {
        case .stopped: return "stopped"
        case .starting: return "starting"
        case .connected: return "connected"
        case .reconnecting: return "reconnecting"
        case .stopping: return "stopping"
        case .loggingOut: return "logging-out"
        }
    }
}

extension SessionGrant {
    static func synthetic(_ cookie: String = "synthetic-cookie") -> SessionGrant {
        SessionGrant(cookie: cookie, lifetime: 36_000)!
    }
}

extension HelperAnswer {
    var status: HelperStatus? { try? get() }
    var refusal: HelperRefusal? {
        if case .failure(let refusal) = self { return refusal }
        return nil
    }
}

extension Helper {
    /// A request from the app's user, or from root for hooks and hand-over, answered in process.
    @discardableResult
    func reply(_ request: HelperRequest, peer: uid_t = 501) -> HelperAnswer { handle(request, peer: peer) }

    /// A request from the app's user, through the same JSON coding as the socket.
    func overTheWire(_ request: HelperRequest) -> HelperReply {
        HelperWire.decodeReply(serve(try! HelperWire.encode(request), peer: 501))
    }
}
