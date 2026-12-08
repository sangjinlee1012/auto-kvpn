// One bounded sign-in worker per attempt, and the decoding of its messages. Never runs as root.
import Foundation

extension WorkerMessage {
    /// One JSON line of `auth_worker.py`. Nil for an event this app does not know, and for `ended`, which the
    /// runner reports as `workerEnded`.
    init?(worker value: [String: Any]) {
        switch value["event"] as? String {
        case "sms-requested": self = .smsRequested
        case "code-requested":
            guard let reply = CodeRequestReply(worker: value["reply"]) else { return nil }
            self = .codeRequested(reply)
        case "code":
            let deadline = (value["deadline"] as? Double).map(Date.init(timeIntervalSince1970:))
            self = .waitingForCode(automatic: value["automatic"] as? Bool == true,
                                   unreadable: (value["reason"] as? String).flatMap(SMSReason.init(rawValue:)),
                                   deadline: deadline)
        case "code-read": self = .codeRead
        case "replacement":
            guard let expiry = value["expires_at"] as? Double else { return nil }
            self = .consentNeeded(deadline: Date(timeIntervalSince1970: expiry))
        case "session":
            // KAIST's lifetime limit is ten hours, as for `SessionGrant`.
            guard let cookie = value["cookie"] as? String, validCookie(cookie),
                  let lifetime = value["lifetime"] as? Double, (1...36_000).contains(lifetime),
                  let authenticatedAt = value["authenticated_at"] as? Double, authenticatedAt.isFinite,
                  authenticatedAt > 0 else {
                self = .invalidSession
                return
            }
            self = .session(SignInSession(cookie: cookie, lifetime: lifetime,
                                          authenticatedAt: Date(timeIntervalSince1970: authenticatedAt)))
        case "error": self = .failed(SignInFailure(workerError: value))
        default: return nil
        }
    }
}

/// What the controller asks of the sign-in worker. Tests give a fake, so no test starts Python.
protocol AuthenticationSession {
    func start(settings: AccountSettings, password: String, expiresAt: Date, event: @escaping ([String: Any]) -> Void) throws
    func submit(code: String) throws
    /// Continue the current verified sign-in after the person agrees to replace another session.
    func confirmReplacement() throws
    func cancel()
}

/// The sign-in worker as a child process: one attempt at a time, its JSON lines delivered on the main thread.
final class Authentication: AuthenticationSession {
    private var process: Process?
    private var input: FileHandle?
    private let queue = DispatchQueue(label: "local.auto-kvpn.authentication")
    private var generation = UUID()
    private let prepareWorker: (Process) throws -> Void

    /// Tests launch a private local child. IPC cannot choose an executable or its arguments.
    init(prepareWorker: @escaping (Process) throws -> Void = Authentication.prepareInstalledWorker) {
        self.prepareWorker = prepareWorker
    }

    private static func prepareInstalledWorker(_ child: Process) throws {
        guard let resources = Bundle.main.resourcePath else { throw KVPNError.message("App resources are missing.") }
        let python = try String(contentsOfFile: resources + "/python-path", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        child.executableURL = URL(fileURLWithPath: python)
        child.arguments = ["-I", resources + "/auth_worker.py"]
        child.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "TERM_PROGRAM": "Auto KVPN"]
    }

    func start(settings: AccountSettings, password: String, expiresAt: Date, event: @escaping ([String: Any]) -> Void) throws {
        guard process == nil else { throw KVPNError.message("A sign-in is already running.") }
        let child = Process()
        try prepareWorker(child)
        let output = Pipe()
        let stdin = Pipe()
        child.standardInput = stdin
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        let token = UUID()
        generation = token
        process = child
        input = stdin.fileHandleForWriting
        do {
            try child.run()
            var data = try JSONSerialization.data(withJSONObject: ["username": settings.username,
                "password": password, "realm": settings.realm, "expires_at": expiresAt.timeIntervalSince1970,
                "automatic_sms": settings.automaticSMS])
            data.append(10)
            try stdin.fileHandleForWriting.write(contentsOf: data)
        } catch {
            cancel()
            throw error
        }
        queue.async { [weak self] in
            var buffer = Data()
            while true {
                let bytes = output.fileHandleForReading.availableData
                if bytes.isEmpty { break }
                buffer.append(bytes)
                guard let self else { return }
                if buffer.count > 16_384 { Self.stop(child); break }
                while let newline = buffer.firstIndex(of: 10) {
                    let line = buffer.prefix(upTo: newline)
                    let value = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
                    buffer.removeSubrange(...newline)
                    if let value {
                        DispatchQueue.main.async { [weak self] in
                            guard self?.generation == token else { return }
                            event(value)
                        }
                    }
                }
            }
            child.waitUntilExit()
            DispatchQueue.main.async { [weak self] in
                guard self?.generation == token else { return }
                self?.process = nil
                self?.input = nil
                event(["event": "ended"])
            }
        }
    }

    func submit(code: String) throws {
        guard let input, process?.isRunning == true else {
            throw KVPNError.message("The pending sign-in has ended.")
        }
        var data = try JSONSerialization.data(withJSONObject: ["code": code])
        data.append(10)
        try input.write(contentsOf: data)
    }

    func confirmReplacement() throws {
        guard let input, process?.isRunning == true else {
            throw KVPNError.message("The pending sign-in has ended. Choose Retry Now.")
        }
        try input.write(contentsOf: Data("{\"replace\":true}\n".utf8))
    }

    func cancel() {
        generation = UUID()
        try? input?.close()
        input = nil
        if let process { Self.stop(process) }
        process = nil
    }

    /// Cancellation cannot leave a blocked worker holding the serial reader queue indefinitely.
    private static func stop(_ child: Process) {
        guard child.isRunning else { return }
        child.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
            if child.isRunning { kill(child.processIdentifier, SIGKILL) }
        }
    }
}
