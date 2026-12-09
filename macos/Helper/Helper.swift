// Root service with a fixed VPN destination, fixed executable and authenticated local requests.
import Foundation
import Darwin

/// The root service: it answers the helper protocol and owns the one OpenConnect process, the tunnel's routes
/// and DNS through `NetworkConfiguration`, and the logout of its session.
final class Helper {
    /// One OpenConnect process and what the helper has seen of it.
    private struct Transport {
        enum Progress {
            /// Started. The network hook has not configured the tunnel yet.
            case starting
            case connected
            /// OpenConnect is reconnecting after an interruption.
            case reconnecting
        }

        let process: Process
        let id: TransportID
        var progress = Progress.starting
        /// Set when the helper itself rejected a network hook. OpenConnect then reports a failed script,
        /// which must not be reported a second time as a hook that never ran.
        var hookRejected = false
    }

    /// Why the transport is being stopped. Only `.logout` publishes the transport's end as Stop evidence and
    /// logs out its session afterwards.
    private enum StopPurpose {
        /// An explicit Stop. The cookie, if any, is logged out once routes and DNS are removed.
        case logout(cookie: String?)
        /// Resume: close the transport so the next start rebuilds routes over the current network.
        case rebuild
        /// The installer replaces this helper. The next helper owns the session.
        case handOver
        /// The setup network hook failed. The session is kept for a retry.
        case setupFailed
    }

    private struct StopRequest {
        let requestedAt = DispatchTime.now()
        var graceSignalSent = false
        var purpose: StopPurpose
    }

    /// The helper's transport and logout, as one value. `status()` derives `TransportPhase` from it.
    private enum TransportState {
        case idle
        case running(Transport)
        case stopping(Transport, StopRequest)
        /// The transport ended for a Stop. `pending` is the cookie still to log out, which waits for verified
        /// route cleanup. Nil while the logout request runs.
        case loggingOut(pending: String?)
    }

    private let lock = NSRecursiveLock()
    private let network: NetworkConfiguration
    private let log: TransportLog?
    private let launchTransport: (Process) throws -> Void
    private let stopGrace: TimeInterval
    private let logOut: (String, @escaping (LogoutResult) -> Void) -> Void
    private let handoff: SessionHandoff?
    private var transport = TransportState.idle
    /// Only the transport closed for a Stop is published as logout evidence.
    private var logoutTransportStop: TransportStop?
    private var logoutResult: LogoutResult?
    /// The session cookie. Cleared when OpenConnect reports it rejected or expired, and by Stop.
    private var cookie: String?
    /// The session's times. They outlive a rejected cookie, so the app can tell an ended session from none.
    private var session: SessionTimes?
    /// The installer asked to keep the session for the next helper. Shutdown then closes the transport
    /// without a logout. An explicit Stop or a new session ends this.
    private var keptForSuccessor = false
    private var networkFailure: NetworkFailure?
    private var hookFailure: HookFailure?
    private var cleanupRetryPending = false
    private var cleanupPolicy = RecoveryPolicy()
    private var outputBuffer = Data()
    /// The latest status, for status requests that arrive while another request holds the lock.
    private var published: HelperStatus!
    private let publishing = NSLock()
    /// Runs the grace-period kill and the cleanup retry at their times. A serial queue of its own always gets a
    /// thread, whereas the shared global queues wait while other busy threads fill every CPU.
    private let timers = DispatchQueue(label: "local.auto-kvpn.helper-timers")

    /// The OpenConnect process while one is managed.
    private var process: Process? {
        switch transport {
        case .running(let current), .stopping(let current, _): return current.process
        case .idle, .loggingOut: return nil
        }
    }

    private var stoppingTransport: Bool {
        if case .stopping = transport { return true }
        return false
    }

    /// A Stop's logout is pending or running, so neither a new session nor a hand-over may start.
    private var loggingOutSession: Bool {
        switch transport {
        case .loggingOut: return true
        case .stopping(_, let request): if case .logout = request.purpose { return true } else { return false }
        case .idle, .running: return false
        }
    }

    private func updateTransport(_ change: (inout Transport) -> Void) {
        switch transport {
        case .running(var current):
            change(&current)
            transport = .running(current)
        case .stopping(var current, let request):
            change(&current)
            transport = .stopping(current, request)
        case .idle, .loggingOut: break
        }
    }

    /// Tests substitute process launch, elapsed grace time, the log file and the hand-over file. None is
    /// controllable through IPC.
    init(network: NetworkConfiguration = NetworkConfiguration(), stopGrace: TimeInterval = 8, log: TransportLog? = nil,
         handoff: SessionHandoff? = nil,
         logOut: @escaping (String, @escaping (LogoutResult) -> Void) -> Void = SessionLogout.start,
         launchTransport: @escaping (Process) throws -> Void = { try $0.run() }) {
        self.network = network
        self.log = log
        self.stopGrace = stopGrace
        self.handoff = handoff
        self.logOut = logOut
        self.launchTransport = launchTransport
        // A session the previous helper kept during an upgrade. The app resumes it without a new sign-in.
        if let kept = handoff?.take() {
            cookie = kept.cookie
            session = SessionTimes(startedAt: kept.startedAt, expiresAt: kept.expires)
            record("Session kept from the previous helper.")
        }
        if network.cleanupFailure != nil { cleanupAndFinish() }
        _ = status()
    }

    /// One request line from the socket, answered with one reply line.
    func serve(_ line: Data?, peer: uid_t) -> Data {
        let answer: HelperAnswer
        switch line.map(HelperWire.decodeRequest) ?? .failure(.invalidRequest) {
        case .success(let request): answer = handle(request, peer: peer)
        case .failure(let refusal): answer = .failure(refusal)
        }
        return (try? HelperWire.encode(answer)) ?? Data()
    }

    func handle(_ request: HelperRequest, peer: uid_t) -> HelperAnswer {
        // A status request never waits for a network hook or cleanup in progress. It gets the latest status.
        if request == .status {
            guard lock.try() else {
                publishing.lock()
                defer { publishing.unlock() }
                return .success(published)
            }
        } else { lock.lock() }
        defer { lock.unlock() }
        var managedHook: HookValues?
        do {
            switch request {
            case .status: break
            case .start(let grant):
                guard case .idle = transport else { return .success(status()) }
                keptForSuccessor = false
                handoff?.discard()
                cookie = grant.cookie
                let started = Date()
                session = SessionTimes(startedAt: started, expiresAt: started.addingTimeInterval(grant.lifetime))
                try start()
            case .resume:
                record("Rebuild requested.")
                if let process, process.isRunning {
                    stopTransport(.rebuild)
                } else { try start() }
            case .stop:
                record("Stop requested.")
                // An explicit Stop ends the session, including one kept for the next helper.
                keptForSuccessor = false
                handoff?.discard()
                let ending = cookie
                cookie = nil
                session = nil
                networkFailure = nil
                switch transport {
                case .running:
                    logoutTransportStop = nil
                    stopTransport(.logout(cookie: ending))
                case .stopping(let current, var stop):
                    if case .logout = stop.purpose {} else {
                        logoutTransportStop = nil
                        stop.purpose = .logout(cookie: ending)
                        transport = .stopping(current, stop)
                    }
                case .idle:
                    if let ending {
                        logoutTransportStop = nil
                        transport = .loggingOut(pending: ending)
                    }
                    cleanupAndFinish()
                case .loggingOut:
                    cleanupAndFinish()
                }
            case .handOver:
                // The installer is about to replace this helper. Keep the session for the next one instead of
                // logging it out, and close the transport, which ends with this process.
                guard peer == 0, let handoff else { throw HelperRefusal.notPermitted }
                record("Hand-over requested.")
                if let cookie, let session, session.expiresAt > Date(), !loggingOutSession {
                    do { try handoff.save(HandedOverSession(cookie: cookie, startedAt: session.startedAt, expires: session.expiresAt)) }
                    catch { throw HelperRefusal.operationFailed }
                    keptForSuccessor = true
                    record("Session kept for the next helper.")
                }
                if let process, process.isRunning { stopTransport(.handOver) }
            case .networkHook(let values):
                guard peer == 0, let process, values["VPNPID"] == String(process.processIdentifier) else {
                    throw HelperRefusal.notPermitted
                }
                managedHook = values
                let reason = values["reason"] ?? ""
                record("Network hook \(reason).")
                switch reason {
                case "pre-init": break
                case "connect":
                    guard !stoppingTransport else { return .success(status()) }
                    let configuration = try TunnelConfiguration(values)
                    _ = status()
                    let began = ProcessInfo.processInfo.systemUptime
                    try network.apply(configuration)
                    record(String(format: "Configured %@ with %d %@-tunnel routes and DNS in %.2f s.", configuration.device,
                                  configuration.networks.count, configuration.full ? "full" : "split",
                                  ProcessInfo.processInfo.systemUptime - began))
                    if case .ipv6 = configuration.server {
                        record("The VPN server is reached over IPv6, outside the tunnel's IPv4 routes, so it has no server route.")
                    }
                    updateTransport { $0.progress = .connected }
                case "reconnect":
                    guard !stoppingTransport else { return .success(status()) }
                    // OpenConnect retains its tunnel across transport recovery.
                    guard network.applied != nil else { throw NetworkFailure.hookFailed }
                    updateTransport { $0.progress = .connected }
                case "attempt-reconnect":
                    guard !stoppingTransport else { return .success(status()) }
                    updateTransport { $0.progress = .reconnecting }
                    // OpenConnect asks again before each attempt, so a missing physical route is not fatal here.
                    do {
                        switch try network.repairServerRoute() {
                        case .followsNetwork: record("The VPN server route follows the current network.")
                        case .notNeeded: record("The VPN server is reached over IPv6 and needs no route.")
                        case .noTunnel: record("No tunnel is configured, so the VPN server needs no route yet.")
                        }
                    } catch {
                        record("The VPN server route could not be repaired: \(Self.name(of: error)).")
                    }
                case "disconnect":
                    network.cleanup()
                    record(network.cleanupFailure.map { "Cleanup is pending: \($0.rawValue)." } ?? "Routes and DNS removed.")
                default: throw HelperRefusal.invalidRequest
                }
            }
            return .success(status())
        } catch {
            if let values = managedHook {
                record("Network hook \(values["reason"] ?? "") failed: \(Self.name(of: error)). Closing the transport.")
                updateTransport { $0.hookRejected = true }
                if case KVPNError.networkUnavailable = error { networkFailure = nil }
                else { networkFailure = error as? NetworkFailure ?? .unclassified }
                if let process, process.isRunning { stopTransport(.setupFailed) }
                return .failure(.operationFailed)
            }
            if let failure = error as? NetworkFailure {
                networkFailure = failure
                return .success(status())
            }
            return .failure(error as? HelperRefusal ?? .operationFailed)
        }
    }

    /// Append to the transport log without this helper's session cookies.
    private func record(_ line: String) {
        var secrets = [cookie].compactMap { $0 }
        switch transport {
        case .loggingOut(let pending?): secrets.append(pending)
        case .stopping(_, let stop): if case .logout(let ending?) = stop.purpose { secrets.append(ending) }
        default: break
        }
        log?.record(line, secrets: secrets)
    }

    /// A fixed name for a network outcome. Free text from other errors is not logged.
    private static func name(of error: Error) -> String {
        if let failure = error as? NetworkFailure { return failure.rawValue }
        if case KVPNError.networkUnavailable = error { return "networkUnavailable" }
        return "unclassified"
    }

    /// Best effort within launchd's ten-second exit limit. Ordinary renewal uses the full logout timeout.
    /// After a hand-over the transport closes without a logout, because the next helper owns the session.
    func shutdown(then finish: @escaping () -> Void = { exit(0) }) {
        lock.lock()
        if keptForSuccessor {
            record("Shutting down. The session stays with the next helper.")
            if let process, process.isRunning { stopTransport(.handOver) } else { cleanupAndFinish() }
            lock.unlock()
        } else {
            lock.unlock()
            _ = handle(.stop, peer: 0)
        }
        // A thread of its own, because this waits up to eight seconds and must start even when every CPU is busy.
        Thread.detachNewThread { [self] in
            let deadline = Date().addingTimeInterval(8)
            while Date() < deadline {
                lock.lock()
                // A logout still waiting for cleanup cannot finish before exit. Only one in flight is awaited.
                let stopped: Bool
                switch transport {
                case .idle, .loggingOut(pending: .some): stopped = true
                case .running, .stopping, .loggingOut(pending: nil): stopped = false
                }
                lock.unlock()
                if stopped { break }
                usleep(100_000)
            }
            lock.lock()
            if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
            network.cleanup()
            lock.unlock()
            finish()
        }
    }

    /// Current status. Every call also becomes the status answered while the lock is busy.
    private func status() -> HelperStatus {
        let phase: TransportPhase
        switch transport {
        case .idle: phase = .stopped
        case .running(let current):
            switch current.progress {
            case .starting: phase = .starting(current.id)
            case .connected: phase = .connected(current.id)
            case .reconnecting: phase = .reconnecting(current.id)
            }
        case .stopping(let current, _): phase = .stopping(current.id)
        case .loggingOut: phase = .loggingOut
        }
        let sessionStatus: SessionStatus
        if let session {
            sessionStatus = cookie != nil && session.expiresAt > Date() ? .held(session) : .ended(session)
        } else { sessionStatus = .none }
        let condition: NetworkCondition
        if let failure = network.cleanupFailure { condition = .cleanupPending(failure) }
        else if let networkFailure { condition = .failed(networkFailure) }
        else { condition = .clean }
        let value = HelperStatus(
            protocol: FormatVersions.helperProtocol,
            build: HelperBuild(version: applicationVersion, openConnect: installedRuntimeVersion),
            transport: phase,
            tunnel: network.applied.map { TunnelNetwork(interface: $0.device, address: $0.address, dns: $0.dns, routes: $0.full ? .full : .split) },
            session: sessionStatus,
            network: condition,
            lastStop: logoutTransportStop == nil && logoutResult == nil ? nil : StopEvidence(transport: logoutTransportStop, logout: logoutResult),
            hook: hookFailure)
        publishing.lock()
        published = value
        publishing.unlock()
        return value
    }

    /// Stop only the owned child. Repeated requests never extend its grace period or signal a later child.
    private func stopTransport(_ purpose: StopPurpose) {
        guard case .running(let current) = transport else { return }
        let child = current.process
        transport = .stopping(current, StopRequest(purpose: purpose))
        // A child that already exited is never signalled, because its process ID may have been reused. Its
        // termination handler, still to run, ends the stop.
        guard child.isRunning else { return }
        record("Closing OpenConnect.")
        kill(child.processIdentifier, SIGHUP)
        timers.asyncAfter(deadline: .now() + stopGrace) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            if case .stopping(let stopping, var stop) = self.transport, stopping.process === child, child.isRunning {
                stop.graceSignalSent = kill(child.processIdentifier, SIGKILL) == 0
                self.transport = .stopping(stopping, stop)
                self.record("OpenConnect did not close within \(Int(self.stopGrace)) s and was force-stopped.")
            }
        }
    }

    /// Logout uses only the cookie this helper owned. It cannot replace an unrelated account session.
    /// Routes/DNS must be removed first: the stopped transport can no longer carry a logout lookup.
    private func finishLogout() {
        guard network.cleanupFailure == nil, case .loggingOut(let pending?) = transport else { return }
        transport = .loggingOut(pending: nil)
        logOut(pending) { [weak self] result in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            self.logoutResult = result
            self.record("Logout: \(result.title).")
            if case .loggingOut(pending: nil) = self.transport { self.transport = .idle }
        }
    }

    /// Cleanup belongs to the helper even if the menu app quits or the user has disconnected.
    /// Only retry known transient failures. No sign-in, SMS or new transport is started here.
    private func cleanupAndFinish() {
        network.cleanup()
        record(network.cleanupFailure.map { "Cleanup is pending: \($0.rawValue)." } ?? "Routes and DNS removed.")
        guard let failure = network.cleanupFailure else {
            cleanupPolicy.networkChanged()
            finishLogout()
            return
        }
        guard failure.retryable, !cleanupRetryPending else { return }
        cleanupRetryPending = true
        timers.asyncAfter(deadline: .now() + cleanupPolicy.delayAfterFailure()) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            self.cleanupRetryPending = false
            guard self.process == nil, self.network.cleanupFailure != nil else { return }
            self.cleanupAndFinish()
        }
    }

    private func start() throws {
        guard case .idle = transport else { return }
        guard let cookie, let session, session.expiresAt > Date() else { throw HelperRefusal.sessionRequired }
        cleanupAndFinish()
        if let failure = network.cleanupFailure { throw failure }
        logoutResult = nil
        logoutTransportStop = nil
        networkFailure = nil
        hookFailure = nil
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        child.arguments = ["-D", "ROOT=" + helperRoot, "-f", helperRoot + "/Transport.sb",
                           helperRoot + "/runtime/openconnect", "--no-system-trust", "--cafile", helperRoot + "/ca.pem",
                           "--protocol=nc", "--disable-ipv6", "--cookie-on-stdin", "--non-inter", "--reconnect-timeout=30",
                           "--force-dpd=20", "--script", helperRoot + "/AutoKVPNHelper --network-hook", "kvpn.kaist.ac.kr"]
        child.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C", "HOME": "/var/empty",
                             "GNUTLS_SYSTEM_PRIORITY_FILE": "/dev/null", "P11_KIT_NO_USER_CONFIG": "1"]
        let input = Pipe()
        let output = Pipe()
        let reader = output.fileHandleForReading
        guard fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK) != -1 else {
            throw HelperRefusal.operationFailed
        }
        child.standardInput = input
        child.standardOutput = output
        child.standardError = output
        child.terminationHandler = { [weak self] ended in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            guard self.process === ended else { return }
            reader.readabilityHandler = nil
            // The final logout line can arrive before exit but after the last readability callback.
            self.readOutput(reader, from: ended)
            var next = TransportState.idle
            if case .stopping(_, let stop) = self.transport, case .logout(let ending) = stop.purpose {
                let elapsed = DispatchTime.now().uptimeNanoseconds - stop.requestedAt.uptimeNanoseconds
                self.logoutTransportStop = TransportStop(seconds: Double(elapsed) / 1_000_000_000,
                    graceSignalSent: stop.graceSignalSent, termination: ended.terminationReason == .uncaughtSignal ? .signal : .exit,
                    status: ended.terminationStatus, hookFailure: self.hookFailure)
                if let ending { next = .loggingOut(pending: ending) }
            }
            self.record("OpenConnect ended: \(ended.terminationReason == .uncaughtSignal ? "signal" : "exit status") \(ended.terminationStatus).")
            self.transport = next
            self.cleanupAndFinish()
        }
        reader.readabilityHandler = { [weak self] handle in
            self?.readOutput(handle, from: child)
        }
        outputBuffer.removeAll(keepingCapacity: true)
        transport = .running(Transport(process: child, id: TransportID(startedAt: Date())))
        do {
            try launchTransport(child)
            record("OpenConnect started.")
            defer { try? input.fileHandleForWriting.close() }
            try input.fileHandleForWriting.write(contentsOf: Data("DSID=\(cookie)\n".utf8))
            try input.fileHandleForWriting.close()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            if child.isRunning {
                stopTransport(.rebuild)
            } else { transport = .idle }
            throw NetworkFailure.runtimeUnavailable
        }
    }

    private func readOutput(_ handle: FileHandle, from source: Process) {
        lock.lock()
        defer { lock.unlock() }
        guard process === source else { return }
        var bytes = [UInt8](repeating: 0, count: 4096)
        // Bound each drain even if a subprocess writing to the pipe has not exited.
        for _ in 0..<16 {
            let count = bytes.withUnsafeMutableBytes { read(handle.fileDescriptor, $0.baseAddress, $0.count) }
            if count == 0 { handle.readabilityHandler = nil }
            guard count > 0 else { return }
            observe(Data(bytes.prefix(count)), from: source)
        }
    }

    private var hookRejected: Bool {
        switch transport {
        case .running(let current), .stopping(let current, _): return current.hookRejected
        case .idle, .loggingOut: return false
        }
    }

    private func observe(_ data: Data, from source: Process) {
        outputBuffer.append(data)
        if outputBuffer.count > 8192 { outputBuffer = outputBuffer.suffix(8192) }
        while let newline = outputBuffer.firstIndex(of: 10) {
            let raw = String(decoding: outputBuffer.prefix(upTo: newline), as: UTF8.self)
            let line = raw.lowercased()
            outputBuffer.removeSubrange(...newline)
            // Raw transport output is never returned. Only its redacted copy is kept, in the transport log.
            record("openconnect: " + raw)
            if line == "logout successful." { logoutResult = LogoutResult(.succeeded) }
            if line == "logout failed." { logoutResult = LogoutResult(.failed) }
            if line.contains("cookie was rejected") || line.contains("session expired") || line.contains("cookie is no longer valid") {
                cookie = nil
            }
            if !stoppingTransport, line.contains("reconnect") && (line.contains("attempt") || line.contains("failed") || line.contains("sleep")) {
                updateTransport { $0.progress = .reconnecting }
            }
            // OpenConnect keeps the tunnel open when its network script fails, so an established
            // encrypted link alone does not mean the address and routes exist.
            if !stoppingTransport, line.contains("esp session established") && network.applied != nil {
                updateTransport { $0.progress = .connected }
            }
            // OpenConnect's network-script failures. Its CSD and HIP script messages have other prefixes.
            let scriptFailed = line.hasPrefix("failed to spawn script '")
                || (line.hasPrefix("script '") && (line.contains("returned error") || line.contains("exited abnormally")))
            if scriptFailed && !hookRejected {
                updateTransport { $0.hookRejected = true }
                let disconnect = stoppingTransport || line.contains("for disconnect:") || network.applied != nil
                let kind: HookFailure.Kind = line.hasPrefix("failed to spawn") ? .launch : (line.contains("exited abnormally") ? .signal : .exit)
                let lastNumber = line.split(whereSeparator: { !$0.isNumber && $0 != "-" }).last.flatMap { Int32($0) }
                hookFailure = HookFailure(stage: disconnect ? .disconnect : .setup, kind: kind,
                                          status: kind == .launch ? HookFailure.launchError(in: line) : lastNumber)
                // A disconnect-hook failure is evidence about teardown. The helper's own verified cleanup
                // still runs after exit and decides whether renewal can continue.
                if !disconnect { networkFailure = .hookFailed; stopTransport(.setupFailed) }
            }
        }
    }
}
