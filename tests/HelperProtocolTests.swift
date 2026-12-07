// The app-helper protocol: its JSON coding, its version rule and the real helper answering through it.
// Also the fake helper states that controller tests build. No socket outside a temporary folder is used.
import Foundation
import Testing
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

extension HelperRequest {
    /// The operation's name on the wire, which controller tests record.
    var operationName: String {
        switch self {
        case .status: return "status"
        case .start: return "start"
        case .resume: return "resume"
        case .stop: return "stop"
        case .handOver: return "handover"
        case .networkHook: return "network"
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

struct HelperProtocolTests {
    private func json(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func aStatusRoundTripsWithEveryFieldAndSnakeCaseKeys() throws {
        let started = Date(timeIntervalSince1970: 1_765_171_325.125)
        let stop = TransportStop(seconds: 1.5, graceSignalSent: false, termination: .exit, status: 0,
                                 hookFailure: HookFailure(stage: .disconnect, kind: .exit, status: 1))
        var status = HelperStatus.connected(startedAt: started, expiresAt: started.addingTimeInterval(36_000))
        status.network = .cleanupPending(.routeObservationFailed)
        status.lastStop = StopEvidence(transport: stop, logout: LogoutResult(.succeeded, code: .http(302)))
        status.hook = HookFailure(stage: .setup, kind: .launch, status: EINTR)
        let data = try HelperWire.encode(.success(status))
        #expect(HelperWire.decodeReply(data) == .status(status))
        let object = try json(data)
        #expect(object["protocol"] as? String == "2.0")
        #expect(Set(object.keys) == ["protocol", "build", "transport", "tunnel", "session", "network", "last_stop", "hook"])
        #expect((object["build"] as? [String: Any])?["open_connect"] as? String == "test")
        #expect(object["transport"] as? [String: String] == ["phase": "connected", "started_at": "2025-12-08T05:22:05.125Z"])
        #expect((object["session"] as? [String: Any])?["state"] as? String == "held")
        #expect(object["network"] as? [String: String] == ["state": "cleanup-pending", "failure": "routeObservationFailed"])
        #expect((object["last_stop"] as? [String: Any])?["logout"] as? [String: AnyHashable] == ["outcome": "succeeded", "http_status": 302])
    }

    @Test(arguments: [TransportPhase.stopped, .starting(TransportID(startedAt: Date(timeIntervalSince1970: 1))),
                      .reconnecting(TransportID(startedAt: Date(timeIntervalSince1970: 2))),
                      .stopping(TransportID(startedAt: Date(timeIntervalSince1970: 3))), .loggingOut])
    func everyTransportPhaseRoundTrips(phase: TransportPhase) throws {
        var status = HelperStatus.stopped
        status.transport = phase
        status.session = .ended(SessionTimes(startedAt: Date(timeIntervalSince1970: 0), expiresAt: Date(timeIntervalSince1970: 36_000)))
        status.network = .failed(.hookFailed)
        #expect(HelperWire.decodeReply(try HelperWire.encode(.success(status))) == .status(status))
    }

    /// INS-2: a 0.3 helper speaks protocol 1 as a bare integer. It is refused by name, never read as a status.
    /// Checks INS-2.
    @Test func anotherMajorVersionIsRefusedByName() {
        let old = #"{"protocol": 1, "phase": "stopped", "running": false, "session_available": false, "version": "0.3.17"}"#
        #expect(HelperWire.decodeReply(Data(old.utf8)) == .incompatible(found: FormatVersion(major: 1, minor: 0)))
        let future = #"{"protocol": "3.0", "anything": true}"#
        #expect(HelperWire.decodeReply(Data(future.utf8)) == .incompatible(found: FormatVersion(major: 3, minor: 0)))
        #expect(HelperWire.decodeReply(Data(#"{"error": "Invalid or incomplete request."}"#.utf8)) == .incompatible(found: nil))
        #expect(HelperWire.decodeReply(Data("not json".utf8)) == .incompatible(found: nil))
    }

    /// A later minor version may add fields. This reader ignores them.
    @Test func aNewerMinorVersionWithAnUnknownFieldIsRead() throws {
        var object = try json(try HelperWire.encode(.success(.stopped)))
        object["protocol"] = "2.7"
        object["added_in_a_minor_version"] = ["value": 1]
        let reply = HelperWire.decodeReply(try JSONSerialization.data(withJSONObject: object))
        var expected = HelperStatus.stopped
        expected.protocol = FormatVersion(major: 2, minor: 7)
        #expect(reply == .status(expected))
    }

    @Test func aRefusalCarriesItsCodeAndVersion() throws {
        let data = try HelperWire.encode(.failure(.sessionRequired))
        #expect(try json(data) as? [String: String] == ["protocol": "2.0", "refused": "session-required"])
        #expect(HelperWire.decodeReply(data) == .refused(.sessionRequired))
        #expect(HelperWire.decodeReply(Data(#"{"protocol": "2.0", "refused": "something-new"}"#.utf8))
            == .incompatible(found: FormatVersions.helperProtocol))
    }

    /// Checks PRG-6.
    @Test func requestsUseExactKeys() throws {
        let start = HelperRequest.start(.synthetic())
        #expect(try json(HelperWire.encode(start)) as? [String: AnyHashable]
            == ["operation": "start", "cookie": "synthetic-cookie", "lifetime": 36_000.0])
        for request in [HelperRequest.status, .resume, .stop, .handOver, start, .networkHook(["reason": "connect", "VPNPID": "7"])] {
            #expect(try HelperWire.decodeRequest(HelperWire.encode(request)).get() == request)
        }
        let refused: [(String, HelperRefusal)] = [
            (#"{"operation": "status", "extra": 1}"#, .invalidRequest),
            (#"{"operation": "start", "cookie": "synthetic-cookie"}"#, .invalidRequest),
            (#"{"operation": "start", "cookie": "bad;cookie", "lifetime": 10}"#, .invalidRequest),
            (#"{"operation": "start", "cookie": "synthetic-cookie", "lifetime": 36001}"#, .invalidRequest),
            (#"{"operation": "network", "values": {"reason": 1}}"#, .invalidRequest),
            (#"{"command": "status"}"#, .invalidRequest),
            (#"{"operation": "reboot"}"#, .unsupportedOperation),
            ("[]", .invalidRequest)]
        for (line, refusal) in refused {
            #expect(throws: refusal) { try HelperWire.decodeRequest(Data(line.utf8)).get() }
        }
    }

    @Test func aSessionGrantNeverPrintsItsCookie() {
        let grant = SessionGrant.synthetic()
        #expect(!"\(grant)".contains("synthetic-cookie"))
        #expect(!String(reflecting: grant).contains("synthetic-cookie"))
        #expect(!"\(HelperRequest.start(grant))".contains("synthetic-cookie"))
    }

    /// The real helper answers an encoded request with a status the app decodes.
    @Test func theRealHelperAnswersThroughTheWire() {
        let helper = Helper(network: NetworkConfiguration(system: SimulatedKernel()), logOut: { _, complete in
            complete(LogoutResult(.succeeded))
        })
        guard case .status(let status) = helper.overTheWire(.status) else {
            Issue.record("Expected a status")
            return
        }
        #expect(status.protocol == FormatVersions.helperProtocol)
        #expect(status.transport == .stopped)
        #expect(status.session == SessionStatus.none)
        #expect(helper.overTheWire(.resume) == .refused(.sessionRequired))
        #expect(HelperWire.decodeReply(helper.serve(nil, peer: 501)) == .refused(.invalidRequest))
    }

    /// Checks PRG-6.
    @Test func helperRejectsCommandsAndUnprivilegedNetworkHooksWithoutEffects() throws {
        let system = SimulatedKernel()
        let helper = Helper(network: NetworkConfiguration(system: system), logOut: { _, complete in
            complete(LogoutResult(.succeeded))
        })
        let requests: [(String, HelperRefusal)] = [
            (#"{"operation": "shell", "command": "example"}"#, .unsupportedOperation),
            (#"{"operation": "start", "cookie": "synthetic-cookie", "lifetime": 36000.0, "script": "example"}"#, .invalidRequest),
            (#"{"operation": "network", "values": {"reason": "connect", "VPNPID": "1"}}"#, .notPermitted)]
        for (line, refusal) in requests {
            #expect(HelperWire.decodeReply(helper.serve(Data(line.utf8), peer: 501)) == .refused(refusal))
        }
        #expect(system.commands.isEmpty)
        #expect(try helper.handle(.status, peer: 501).get().network == .clean)
    }
}
