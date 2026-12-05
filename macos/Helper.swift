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
    private let launchTransport: (Process) throws -> Void
    private let stopGrace: TimeInterval
    private let logOut: (String, @escaping (LogoutResult) -> Void) -> Void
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
    private var phase = "stopped"
    private var message = "Disconnected."
    private var networkError: String?
    // Set when the helper itself rejected a network hook. OpenConnect then reports a failed script,
    // which must not be reported a second time as a hook that never ran.
    private var hookRejected = false
    private var outputBuffer = Data()
    private var started = Date.distantPast

    /// Tests substitute process launch and elapsed grace time. Neither is controllable through IPC.
    init(network: NetworkConfiguration = NetworkConfiguration(), stopGrace: TimeInterval = 8,
         logOut: @escaping (String, @escaping (LogoutResult) -> Void) -> Void = SessionLogout.start,
         launchTransport: @escaping (Process) throws -> Void = { try $0.run() }) {
        self.network = network
        self.stopGrace = stopGrace
        self.logOut = logOut
        self.launchTransport = launchTransport
    }

    func handle(_ body: [String: Any], peer: uid_t) -> [String: Any] {
        lock.lock()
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
                cookie = supplied
                sessionStarted = Date()
                expires = sessionStarted.addingTimeInterval(lifetime)
                try start()
            case "resume":
                guard body.count == 1 else { throw KVPNError.message("Unexpected request fields.") }
                if let process, process.isRunning {
                    stopTransport(process)
                    message = "Closing the previous transport before rebuilding routes."
                } else { try start() }
            case "stop":
                guard body.count == 1 else { throw KVPNError.message("Unexpected request fields.") }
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
                networkError = nil
                if let process, process.isRunning {
                    stopTransport(process)
                } else { network.cleanup(); finishLogout() }
                message = "Disconnecting."
            case "network":
                guard peer == 0, let values = body["values"] as? [String: String],
                      let process, values["VPNPID"] == String(process.processIdentifier) else {
                    throw KVPNError.message("Network hooks require the managed root process.")
                }
                managedHook = true
                switch values["reason"] {
                case "pre-init": break
                case "connect":
                    guard !stoppingTransport else { return status() }
                    try network.apply(TunnelConfiguration(values))
                    phase = "connected"
                    message = "VPN interface and routes are configured."
                case "reconnect":
                    guard !stoppingTransport else { return status() }
                    // OpenConnect retains its tunnel across transport recovery.
                    phase = "connected"
                    message = "VPN transport recovered."
                case "attempt-reconnect":
                    if !stoppingTransport { phase = "recovering"; message = "VPN transport interrupted." }
                case "disconnect": network.cleanup()
                default: throw KVPNError.message("Unsupported network hook.")
                }
            default: throw KVPNError.message("Unsupported operation.")
            }
            return status()
        } catch {
            if managedHook {
                hookRejected = true
                if case KVPNError.networkUnavailable = error { networkError = nil }
                else { networkError = error.localizedDescription }
                if let process, process.isRunning { stopTransport(process) }
            }
            return ["error": error.localizedDescription]
        }
    }

    /// Best effort within launchd's ten-second exit limit. Ordinary renewal uses the full logout timeout.
    func shutdown() {
        _ = handle(["operation": "stop"], peer: 0)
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
            exit(0)
        }
    }

    private func status() -> [String: Any] {
        var fields: [String: Any] = ["protocol": helperProtocolVersion, "version": applicationVersion, "runtime": installedRuntimeVersion,
         "phase": phase, "message": message, "network_error": networkError ?? network.cleanupIssue ?? "", "running": process?.isRunning ?? false,
         "session_available": cookie != nil && expires > Date(), "expires_at": expires.timeIntervalSince1970,
         "session_started_at": cookie == nil ? 0.0 : sessionStarted.timeIntervalSince1970,
         "interface": network.device ?? "", "address": network.address ?? "",
         "dns": network.applied?.dns ?? [], "routes": network.applied.map { $0.full ? "full" : "split" } ?? "",
         "started_at": started.timeIntervalSince1970]
        fields.merge(logoutResult?.helperFields ?? ["logout": ""]) { _, current in current }
        if let logoutTransportStop { fields["transport_stop"] = logoutTransportStop.helperFields }
        return fields
    }

    /// Stop only the owned child. Repeated requests never extend its grace period or signal a later child.
    private func stopTransport(_ child: Process) {
        if stoppingTransport { return }
        pendingTransportStop = PendingTransportStop()
        phase = "stopping"
        kill(child.processIdentifier, SIGHUP)
        DispatchQueue.global().asyncAfter(deadline: .now() + stopGrace) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            if self.process === child, child.isRunning {
                self.pendingTransportStop?.graceSignalSent = kill(child.processIdentifier, SIGKILL) == 0
            }
        }
    }

    /// Logout uses only the cookie this helper owned. It cannot replace an unrelated account session.
    /// Routes/DNS must be removed first: the stopped transport can no longer carry a logout lookup.
    private func finishLogout() {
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
            self.loggingOut = false
            self.phase = "stopped"
            self.message = result.outcome.title + "."
        }
    }

    private func start() throws {
        guard process == nil, !loggingOut, logoutCookie == nil else { return }
        guard let cookie, expires > Date() else { throw KVPNError.message("A new sign-in is required.") }
        logoutResult = nil
        logoutTransportStop = nil
        networkError = nil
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
                    status: ended.terminationStatus)
            }
            self.pendingTransportStop = nil
            self.recordingLogoutTransportStop = false
            self.network.cleanup()
            self.message = ended.terminationStatus == 0 ? "VPN transport stopped." : "VPN transport exited. Recovery is pending."
            self.finishLogout()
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
            defer { try? input.fileHandleForWriting.close() }
            try input.fileHandleForWriting.write(contentsOf: Data("DSID=\(cookie)\n".utf8))
            try input.fileHandleForWriting.close()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            if child.isRunning {
                stopTransport(child)
            } else { process = nil; phase = "stopped" }
            throw KVPNError.message("Could not launch the installed VPN runtime.")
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
            let line = String(decoding: outputBuffer.prefix(upTo: newline), as: UTF8.self).lowercased()
            outputBuffer.removeSubrange(...newline)
            // Raw transport output is never persisted or returned, even on errors.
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
                networkError = "The VPN network setup did not run, so no traffic can pass. Reinstall Auto KVPN, then choose Retry Now."
                stopTransport(source)
            }
        }
    }
}
