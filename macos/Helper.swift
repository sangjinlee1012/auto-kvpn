// Root service with a fixed VPN destination, fixed executable and authenticated local requests.
import Foundation
import Darwin

final class Helper {
    private let lock = NSRecursiveLock()
    private let network: NetworkConfiguration
    private var process: Process?
    private var cookie: String?
    private var expires = Date.distantPast
    private var phase = "stopped"
    private var message = "Disconnected."
    private var networkError: String?
    // Set when the helper itself rejected a network hook. OpenConnect then reports a failed script,
    // which must not be reported a second time as a hook that never ran.
    private var hookRejected = false
    private var outputBuffer = Data()
    private var started = Date.distantPast

    init(network: NetworkConfiguration = NetworkConfiguration()) { self.network = network }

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
                guard process == nil else { return status() }
                cookie = supplied
                expires = Date().addingTimeInterval(lifetime)
                try start()
            case "resume":
                guard body.count == 1 else { throw KVPNError.message("Unexpected request fields.") }
                if let process, process.isRunning {
                    kill(process.processIdentifier, SIGHUP)
                    phase = "stopping"
                    message = "Closing the previous transport before rebuilding routes."
                } else { try start() }
            case "stop":
                guard body.count == 1 else { throw KVPNError.message("Unexpected request fields.") }
                cookie = nil
                expires = .distantPast
                networkError = nil
                if let process, process.isRunning {
                    kill(process.processIdentifier, SIGTERM)
                    phase = "stopping"
                } else { network.cleanup(); phase = "stopped" }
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
                    try network.apply(TunnelConfiguration(values))
                    phase = "connected"
                    message = "VPN interface and routes are configured."
                case "reconnect":
                    // OpenConnect retains its tunnel across transport recovery.
                    phase = "connected"
                    message = "VPN transport recovered."
                case "attempt-reconnect": phase = "recovering"; message = "VPN transport interrupted."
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
                if let process, process.isRunning { kill(process.processIdentifier, SIGHUP) }
            }
            return ["error": error.localizedDescription]
        }
    }

    func shutdown() {
        lock.lock()
        cookie = nil
        expires = .distantPast
        if let process, process.isRunning { kill(process.processIdentifier, SIGTERM) }
        lock.unlock()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [self] in
            lock.lock()
            if let process, process.isRunning { kill(process.processIdentifier, SIGKILL) }
            network.cleanup()
            lock.unlock()
            exit(0)
        }
    }

    private func status() -> [String: Any] {
        ["phase": phase, "message": message, "network_error": networkError ?? network.cleanupIssue ?? "", "running": process?.isRunning ?? false,
         "session_available": cookie != nil && expires > Date(), "expires_at": expires.timeIntervalSince1970,
         "interface": network.device ?? "", "address": network.address ?? "",
         "dns": network.applied?.dns ?? [], "routes": network.applied.map { $0.full ? "full" : "split" } ?? "",
         "started_at": started.timeIntervalSince1970]
    }

    private func start() throws {
        guard process == nil else { return }
        guard let cookie, expires > Date() else { throw KVPNError.message("A new sign-in is required.") }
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
        child.standardInput = input
        child.standardOutput = output
        child.standardError = output
        child.terminationHandler = { [weak self] ended in
            guard let self else { return }
            self.lock.lock()
            defer { self.lock.unlock() }
            guard self.process === ended else { return }
            output.fileHandleForReading.readabilityHandler = nil
            self.process = nil
            self.network.cleanup()
            self.phase = "stopped"
            self.message = ended.terminationStatus == 0 ? "VPN transport stopped." : "VPN transport exited. Recovery is pending."
        }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            self?.observe(data, from: child)
        }
        outputBuffer.removeAll(keepingCapacity: true)
        process = child
        started = Date()
        phase = "connecting"
        message = "Starting VPN transport."
        do {
            try child.run()
            defer { try? input.fileHandleForWriting.close() }
            try input.fileHandleForWriting.write(contentsOf: Data("DSID=\(cookie)\n".utf8))
            try input.fileHandleForWriting.close()
        } catch {
            output.fileHandleForReading.readabilityHandler = nil
            if child.isRunning {
                kill(child.processIdentifier, SIGTERM)
                phase = "stopping"
            } else { process = nil; phase = "stopped" }
            throw KVPNError.message("Could not launch the installed VPN runtime.")
        }
    }

    private func observe(_ data: Data, from source: Process) {
        lock.lock()
        defer { lock.unlock() }
        guard process === source else { return }
        outputBuffer.append(data)
        if outputBuffer.count > 8192 { outputBuffer = outputBuffer.suffix(8192) }
        while let newline = outputBuffer.firstIndex(of: 10) {
            let line = String(decoding: outputBuffer.prefix(upTo: newline), as: UTF8.self).lowercased()
            outputBuffer.removeSubrange(...newline)
            // Raw transport output is never persisted or returned, even on errors.
            if line.contains("cookie was rejected") || line.contains("session expired") || line.contains("cookie is no longer valid") {
                cookie = nil
                expires = .distantPast
            }
            if line.contains("reconnect") && (line.contains("attempt") || line.contains("failed") || line.contains("sleep")) {
                phase = "recovering"
                message = "VPN transport interrupted."
            }
            // OpenConnect keeps the tunnel open when its network script fails, so an established
            // encrypted link alone does not mean the address and routes exist.
            if line.contains("esp session established") && network.device != nil { phase = "connected" }
            // OpenConnect's network-script failures. Its CSD and HIP script messages have other prefixes.
            let scriptFailed = line.hasPrefix("failed to spawn script '")
                || (line.hasPrefix("script '") && (line.contains("returned error") || line.contains("exited abnormally")))
            if scriptFailed && !hookRejected {
                hookRejected = true
                networkError = "The VPN network setup did not run, so no traffic can pass. Reinstall Auto KVPN, then choose Retry Now."
                kill(source.processIdentifier, SIGHUP)
            }
        }
    }
}
