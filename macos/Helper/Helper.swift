// Root service with a fixed VPN destination, fixed executable and authenticated local requests.
import Foundation
import Darwin

final class Helper {
    private struct PendingTransportStop {
        let requestedAt = DispatchTime.now()
        var graceSignalSent = false
    }

    private let lock = NSRecursiveLock()
    private let network: NetworkConfiguration
    private let log: TransportLog?
    private let launchTransport: (Process) throws -> Void
    private let stopGrace: TimeInterval
    private let logOut: (String, @escaping (LogoutResult) -> Void) -> Void
    private let handoff: SessionHandoff?
    private var process: Process?
    private var pendingTransportStop: PendingTransportStop?
    private var stoppingTransport: Bool { pendingTransportStop != nil }
    /// Only the transport closed for a Stop operation is published as logout evidence.
    private var recordingLogoutTransportStop = false
    private var logoutTransportStop: TransportStop?
    private var logoutResult: LogoutResult?
    private var logoutCookie: String?
    private var loggingOut = false
    private var cookie: String?
    private var expires = Date.distantPast
    private var sessionStarted = Date.distantPast
    /// The installer asked to keep the session for the next helper. Shutdown then closes the transport
    /// without a logout. An explicit Stop or a new session ends this.
    private var keptForSuccessor = false
    private var phase = "stopped"
    private var message = "Disconnected."
    private var networkFailure: NetworkFailure?
    private var hookFailure: HookFailure?
    private var cleanupRetryPending = false
    private var cleanupPolicy = RecoveryPolicy()
    // Set when the helper itself rejected a network hook. OpenConnect then reports a failed script,
    // which must not be reported a second time as a hook that never ran.
    private var hookRejected = false
    private var outputBuffer = Data()
    private var started = Date.distantPast
    /// The latest status, for status requests that arrive while another request holds the lock.
    private var published: [String: Any] = [:]
    private let publishing = NSLock()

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
            sessionStarted = kept.startedAt
            expires = kept.expires
            message = "The VPN session was kept through the helper upgrade."
            record("Session kept from the previous helper.")
        }
        if network.cleanupFailure != nil { cleanupAndFinish() }
        _ = status()
    }

    func handle(_ body: [String: Any], peer: uid_t) -> [String: Any] {
        // A status request never waits for a network hook or cleanup in progress. It gets the latest status.
        if body.count == 1 && body["operation"] as? String == "status" {
            guard lock.try() else {
                publishing.lock()
                defer { publishing.unlock() }
                return published
            }
        } else { lock.lock() }
        defer { lock.unlock() }
        var managedHook = false
        do {
            guard let operation = body["operation"] as? String else { throw KVPNError.message("Missing operation.") }
            switch operation {
            case "status":
                guard body.count == 1 else { throw KVPNError.message("Unexpected request fields.") }
            case "start":
                guard Set(body.keys) == ["operation", "cookie", "lifetime"],
                      let supplied = body["cookie"] as? String, validCookie(supplied),
                      let lifetime = body["lifetime"] as? Double, lifetime.isFinite,
                      (1...36_000).contains(lifetime) else { throw KVPNError.message("Invalid session.") }
                guard process == nil, !loggingOut, logoutCookie == nil else { return status() }
                keptForSuccessor = false
                handoff?.discard()
                cookie = supplied
                sessionStarted = Date()
                expires = sessionStarted.addingTimeInterval(lifetime)
                try start()
            case "resume":
                guard body.count == 1 else { throw KVPNError.message("Unexpected request fields.") }
                record("Rebuild requested.")
                if let process, process.isRunning {
                    stopTransport(process)
                    message = "Closing the previous transport before rebuilding routes."
                } else { try start() }
            case "stop":
                guard body.count == 1 else { throw KVPNError.message("Unexpected request fields.") }
                record("Stop requested.")
                // An explicit Stop ends the session, including one kept for the next helper.
                keptForSuccessor = false
                handoff?.discard()
                if logoutCookie == nil && !loggingOut {
                    if let process, process.isRunning {
                        recordingLogoutTransportStop = true
                        logoutTransportStop = nil
                    } else if cookie != nil {
                        logoutTransportStop = nil
                    }
                    logoutCookie = cookie
                }
                cookie = nil
                expires = .distantPast
                networkFailure = nil
                if let process, process.isRunning {
                    stopTransport(process)
                } else { cleanupAndFinish() }
                message = "Disconnecting."
            case "handover":
                // The installer is about to replace this helper. Keep the session for the next one instead of
                // logging it out, and close the transport, which ends with this process.
                guard peer == 0, body.count == 1, let handoff else { throw KVPNError.message("Only the installer can hand over the session.") }
                record("Hand-over requested.")
                if let cookie, expires > Date(), logoutCookie == nil, !loggingOut {
                    try handoff.save(HandedOverSession(cookie: cookie, startedAt: sessionStarted, expires: expires))
                    keptForSuccessor = true
                    record("Session kept for the next helper.")
                }
                if let process, process.isRunning {
                    stopTransport(process)
                    message = "Closing the tunnel for the helper upgrade."
                }
            case "network":
                guard peer == 0, let values = body["values"] as? [String: String],
                      let process, values["VPNPID"] == String(process.processIdentifier) else {
                    throw KVPNError.message("Network hooks require the managed root process.")
                }
                managedHook = true
                let reason = values["reason"] ?? ""
                record("Network hook \(reason).")
                switch reason {
                case "pre-init": break
                case "connect":
                    guard !stoppingTransport else { return status() }
                    let configuration = try TunnelConfiguration(values)
                    message = "Configuring the VPN interface, routes and DNS."
                    _ = status()
                    let began = ProcessInfo.processInfo.systemUptime
                    try network.apply(configuration)
                    record(String(format: "Configured %@ with %d %@-tunnel routes and DNS in %.2f s.", configuration.device,
                                  configuration.networks.count, configuration.full ? "full" : "split",
                                  ProcessInfo.processInfo.systemUptime - began))
                    phase = "connected"
                    message = "VPN interface and routes are configured."
                case "reconnect":
                    guard !stoppingTransport else { return status() }
                    // OpenConnect retains its tunnel across transport recovery.
                    guard network.applied != nil else { throw NetworkFailure.hookFailed }
                    phase = "connected"
                    message = "VPN transport recovered."
                case "attempt-reconnect":
                    guard !stoppingTransport else { return status() }
                    phase = "recovering"
                    message = "VPN transport interrupted."
                    // OpenConnect asks again before each attempt, so a missing physical route is not fatal here.
                    do {
                        try network.repairServerRoute()
                        record("The VPN server route follows the current network.")
                    } catch {
                        message = "VPN transport interrupted. Waiting for a network route to the VPN server."
                        record("The VPN server route could not be repaired: \(Self.name(of: error)).")
                    }
                case "disconnect":
                    network.cleanup()
                    record(network.cleanupFailure.map { "Cleanup is pending: \($0.rawValue)." } ?? "Routes and DNS removed.")
                default: throw KVPNError.message("Unsupported network hook.")
                }
            default: throw KVPNError.message("Unsupported operation.")
            }
            return status()
        } catch {
            if managedHook {
                record("Network hook \(((body["values"] as? [String: String])?["reason"]) ?? "") failed: \(Self.name(of: error)). Closing the transport.")
                hookRejected = true
                if case KVPNError.networkUnavailable = error { networkFailure = nil }
                else { networkFailure = error as? NetworkFailure ?? .unclassified }
                if let process, process.isRunning { stopTransport(process) }
            }
            if let failure = error as? NetworkFailure, !managedHook {
                networkFailure = failure
                return status()
            }
            return ["error": error.localizedDescription]
        }
    }

    /// Append to the transport log without this helper's session cookies.
    private func record(_ line: String) {
        log?.record(line, secrets: [cookie, logoutCookie].compactMap { $0 })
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
            if let process, process.isRunning { stopTransport(process) } else { cleanupAndFinish() }
            lock.unlock()
        } else {
            lock.unlock()
            _ = handle(["operation": "stop"], peer: 0)
        }
        DispatchQueue.global().async { [self] in
            let deadline = Date().addingTimeInterval(8)
            while Date() < deadline {
                lock.lock()
                let stopped = process == nil && !loggingOut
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
    private func status() -> [String: Any] {
        var fields: [String: Any] = ["protocol": helperProtocolVersion, "version": applicationVersion, "runtime": installedRuntimeVersion,
         "phase": phase, "message": message, "network_error": (network.cleanupFailure ?? networkFailure)?.localizedDescription ?? "",
         "network_failure": (network.cleanupFailure ?? networkFailure)?.rawValue ?? "", "cleanup_pending": network.cleanupFailure != nil,
         "running": process?.isRunning ?? false,
         "session_available": cookie != nil && expires > Date(), "expires_at": expires.timeIntervalSince1970,
         "session_started_at": cookie == nil ? 0.0 : sessionStarted.timeIntervalSince1970,
         "interface": network.device ?? "", "address": network.address ?? "",
         "dns": network.applied?.dns ?? [], "routes": network.applied.map { $0.full ? "full" : "split" } ?? "",
         "started_at": started.timeIntervalSince1970]
        fields.merge(logoutResult?.helperFields ?? ["logout": ""]) { _, current in current }
        if let logoutTransportStop { fields["transport_stop"] = logoutTransportStop.helperFields }
        if let hookFailure { fields["network_hook"] = hookFailure.helperFields }
        publishing.lock()
        published = fields
        publishing.unlock()
        return fields
    }

    /// Stop only the owned child. Repeated requests never extend its grace period or signal a later child.
    private func stopTransport(_ child: Process) {
        if stoppingTransport { return }
        pendingTransportStop = PendingTransportStop()
        phase = "stopping"
        record("Closing OpenConnect.")
        kill(child.processIdentifier, SIGHUP)
        DispatchQueue.global().asyncAfter(deadline: .now() + stopGrace) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            if self.process === child, child.isRunning {
                self.pendingTransportStop?.graceSignalSent = kill(child.processIdentifier, SIGKILL) == 0
                self.record("OpenConnect did not close within \(Int(self.stopGrace)) s and was force-stopped.")
            }
        }
    }

    /// Logout uses only the cookie this helper owned. It cannot replace an unrelated account session.
    /// Routes/DNS must be removed first: the stopped transport can no longer carry a logout lookup.
    private func finishLogout() {
        guard network.cleanupFailure == nil else { return }
        guard !loggingOut else { return }
        guard let previous = logoutCookie else { phase = "stopped"; return }
        logoutCookie = nil
        loggingOut = true
        phase = "stopping"
        message = "Logging out of the previous KVPN session."
        logOut(previous) { [weak self] result in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            self.logoutResult = result
            self.record("Logout: \(result.title).")
            self.loggingOut = false
            self.phase = "stopped"
            self.message = result.outcome.title + "."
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
        phase = "stopping"
        message = failure.localizedDescription
        guard failure.retryable, !cleanupRetryPending else { return }
        cleanupRetryPending = true
        DispatchQueue.global().asyncAfter(deadline: .now() + cleanupPolicy.delayAfterFailure()) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            self.cleanupRetryPending = false
            guard self.process == nil, self.network.cleanupFailure != nil else { return }
            self.cleanupAndFinish()
        }
    }

    private func start() throws {
        guard process == nil, !loggingOut, logoutCookie == nil else { return }
        guard let cookie, expires > Date() else { throw KVPNError.message("A new sign-in is required.") }
        cleanupAndFinish()
        if let failure = network.cleanupFailure { throw failure }
        logoutResult = nil
        logoutTransportStop = nil
        networkFailure = nil
        hookFailure = nil
        hookRejected = false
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
            throw KVPNError.message("Could not prepare VPN transport diagnostics.")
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
            self.process = nil
            if self.recordingLogoutTransportStop, let stop = self.pendingTransportStop {
                let elapsed = DispatchTime.now().uptimeNanoseconds - stop.requestedAt.uptimeNanoseconds
                self.logoutTransportStop = TransportStop(seconds: Double(elapsed) / 1_000_000_000,
                    graceSignalSent: stop.graceSignalSent, termination: ended.terminationReason == .uncaughtSignal ? .signal : .exit,
                    status: ended.terminationStatus, hookFailure: self.hookFailure)
            }
            self.record("OpenConnect ended: \(ended.terminationReason == .uncaughtSignal ? "signal" : "exit status") \(ended.terminationStatus).")
            self.pendingTransportStop = nil
            self.recordingLogoutTransportStop = false
            self.message = ended.terminationStatus == 0 ? "VPN transport stopped." : "VPN transport exited. Recovery is pending."
            self.cleanupAndFinish()
        }
        reader.readabilityHandler = { [weak self] handle in
            self?.readOutput(handle, from: child)
        }
        outputBuffer.removeAll(keepingCapacity: true)
        process = child
        started = Date()
        phase = "connecting"
        message = "Starting VPN transport."
        do {
            try launchTransport(child)
            record("OpenConnect started.")
            defer { try? input.fileHandleForWriting.close() }
            try input.fileHandleForWriting.write(contentsOf: Data("DSID=\(cookie)\n".utf8))
            try input.fileHandleForWriting.close()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            if child.isRunning {
                stopTransport(child)
            } else { process = nil; phase = "stopped" }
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
                phase = "recovering"
                message = "VPN transport interrupted."
            }
            // OpenConnect keeps the tunnel open when its network script fails, so an established
            // encrypted link alone does not mean the address and routes exist.
            if !stoppingTransport, line.contains("esp session established") && network.device != nil { phase = "connected" }
            // OpenConnect's network-script failures. Its CSD and HIP script messages have other prefixes.
            let scriptFailed = line.hasPrefix("failed to spawn script '")
                || (line.hasPrefix("script '") && (line.contains("returned error") || line.contains("exited abnormally")))
            if scriptFailed && !hookRejected {
                hookRejected = true
                let disconnect = stoppingTransport || line.contains("for disconnect:") || network.applied != nil
                let kind: HookFailure.Kind = line.hasPrefix("failed to spawn") ? .launch : (line.contains("exited abnormally") ? .signal : .exit)
                let lastNumber = line.split(whereSeparator: { !$0.isNumber && $0 != "-" }).last.flatMap { Int32($0) }
                hookFailure = HookFailure(stage: disconnect ? .disconnect : .setup, kind: kind,
                                          status: kind == .launch ? HookFailure.launchError(in: line) : lastNumber)
                // A disconnect-hook failure is evidence about teardown. Our own verified cleanup
                // still runs after exit and decides whether renewal can continue.
                if !disconnect { networkFailure = .hookFailed; stopTransport(source) }
            }
        }
    }
}
