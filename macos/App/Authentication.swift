// One bounded sign-in worker per attempt, and the decoding of its messages. Never runs as root.
import Foundation

/// The kinds of event in the worker's JSON lines (`auth_worker.py`, `emit`), a closed set.
enum WorkerEvent: String, CaseIterable {
    case requestingCode = "requesting-code"
    case codeRequested = "code-requested"
    case code
    case codeRead = "code-read"
    case replacement
    case session
    case error
}

extension WorkerMessage {
    /// One JSON line of `auth_worker.py`. Nil for an event this app does not know or whose fields it cannot
    /// read: `unreadable(worker:)` says which, for the diagnostic messages.
    init?(worker value: [String: Any]) {
        guard let kind = (value["event"] as? String).flatMap(WorkerEvent.init(rawValue:)) else { return nil }
        switch kind {
        case .requestingCode: self = .requestingCode
        case .codeRequested:
            guard let reply = CodeRequestReply(worker: value["reply"]) else { return nil }
            self = .codeRequested(reply)
        case .code:
            let deadline = (value["deadline"] as? Double).map(Date.init(timeIntervalSince1970:))
            self = .waitingForCode(automatic: value["automatic"] as? Bool == true,
                                   unreadable: (value["reason"] as? String).flatMap(SMSReason.init(rawValue:)),
                                   deadline: deadline)
        case .codeRead: self = .codeRead
        case .replacement:
            guard let expiry = value["expires_at"] as? Double else { return nil }
            self = .consentNeeded(deadline: Date(timeIntervalSince1970: expiry))
        case .session:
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
        case .error: self = .failed(SignInFailure(workerError: value))
        }
    }

    /// The diagnostic message for KAIST's form about another active session, from the `fields` of the worker's
    /// `replacement` event: each input's type and name, which the worker redacts, and never a value. The form
    /// decides whether **Replace Other Session** works, and several inputs with one name tell how many sessions it
    /// lists. Nil for another event, or when no field can be read.
    static func confirmationFields(worker value: [String: Any]) -> String? {
        struct Field: Decodable {
            let type: ReplyText
            let name: ReplyText
        }
        guard value["event"] as? String == WorkerEvent.replacement.rawValue, let fields = value["fields"] as? [Any],
              let data = try? JSONSerialization.data(withJSONObject: fields),
              let read = try? JSONDecoder().decode([Field].self, from: data), !read.isEmpty else { return nil }
        return "KAIST's form about the other session has these fields, as type and name: "
            + read.map { "\($0.type.summary) \($0.name.summary)" }.joined(separator: ", ") + "."
    }

    /// The diagnostic message for a worker line that `init(worker:)` does not read. A known kind is named. An
    /// unknown one is not, because its text comes from the worker, which holds the password and the cookie.
    static func unreadable(worker value: [String: Any]) -> String {
        guard let kind = (value["event"] as? String).flatMap(WorkerEvent.init(rawValue:)) else {
            return "The sign-in worker sent an event of a kind this app does not know. It was not read."
        }
        return "The sign-in worker sent a \(kind.rawValue) event whose fields this app cannot read. It was not read."
    }
}

/// What the controller asks of the sign-in worker. Tests give a fake, so no test starts Python.
protocol AuthenticationSession {
    /// Start one attempt. `event` receives each JSON object line of the worker and, after it exits,
    /// `["event": "ended"]`. `note` receives fixed diagnostic sentences about what the worker did that the app
    /// does not read, such as its error output and exit status (`WorkerEnd`), never its text. Neither is
    /// called after `cancel`.
    func start(settings: AccountSettings, password: String, expiresAt: Date,
               event: @escaping ([String: Any]) -> Void, note: @escaping (String) -> Void) throws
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

    /// A line of standard output longer than this many bytes stops the worker: its events are short.
    static let outputLimit = 16_384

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

    func start(settings: AccountSettings, password: String, expiresAt: Date,
               event: @escaping ([String: Any]) -> Void, note: @escaping (String) -> Void) throws {
        guard process == nil else { throw KVPNError.message("A sign-in is already running.") }
        let child = Process()
        try prepareWorker(child)
        let output = Pipe()
        let errors = Pipe()
        let stdin = Pipe()
        child.standardInput = stdin
        child.standardOutput = output
        child.standardError = errors
        let token = UUID()
        generation = token
        process = child
        input = stdin.fileHandleForWriting
        do {
            try child.run()
            var data = try JSONSerialization.data(withJSONObject: ["username": settings.username,
                "password": password, "realm": settings.realm, "expires_at": expiresAt.timeIntervalSince1970,
                "delivery": settings.codeDelivery.rawValue])
            data.append(10)
            try stdin.fileHandleForWriting.write(contentsOf: data)
        } catch {
            cancel()
            throw error
        }
        // Standard error is read to its end, so the worker never blocks on a full pipe, and only its last bytes
        // are kept (`WorkerEnd.errorTailLimit`). Each attempt has its own reader, so a cancelled worker's open
        // pipe never delays the next attempt.
        let errorQueue = DispatchQueue(label: "local.auto-kvpn.authentication.errors")
        var errorTail = Data()
        errorQueue.async {
            while true {
                let bytes = errors.fileHandleForReading.availableData
                if bytes.isEmpty { break }
                errorTail.append(bytes)
                if errorTail.count > WorkerEnd.errorTailLimit {
                    errorTail.removeFirst(errorTail.count - WorkerEnd.errorTailLimit)
                }
            }
        }
        queue.async { [weak self] in
            var buffer = Data()
            var end = WorkerEnd()
            while true {
                let bytes = output.fileHandleForReading.availableData
                if bytes.isEmpty { break }
                buffer.append(bytes)
                guard self != nil else { return }
                if buffer.count > Self.outputLimit { end.overflowed = true; Self.stop(child); break }
                while let newline = buffer.firstIndex(of: 10) {
                    let line = buffer.prefix(upTo: newline)
                    let value = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
                    buffer.removeSubrange(...newline)
                    guard let value else { end.unreadLines += 1; continue }
                    if let kind = value["event"] as? String, [WorkerEvent.session, .error].map(\.rawValue).contains(kind) {
                        end.reportedResult = true
                    }
                    DispatchQueue.main.async { [weak self] in
                        guard self?.generation == token else { return }
                        event(value)
                    }
                }
            }
            // Output that ends without a line end is a line the app did not read.
            if !end.overflowed && !buffer.isEmpty { end.unreadLines += 1 }
            child.waitUntilExit()
            end.exit = WorkerEnd.Exit(child)
            // The error reader ends once every holder of the pipe has exited, as standard output did.
            end.errorTail = errorQueue.sync { errorTail }
            let diagnostic = end.diagnostic
            DispatchQueue.main.async { [weak self] in
                guard self?.generation == token else { return }
                self?.process = nil
                self?.input = nil
                if let diagnostic { note(diagnostic) }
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
        processDeadlines.asyncAfter(deadline: .now() + 1) {
            if child.isRunning { kill(child.processIdentifier, SIGKILL) }
        }
    }
}

/// How one worker ended, for the diagnostic messages: its exit, what it wrote that the app did not read, and the
/// tail of its error output reduced to names fixed by the source code.
struct WorkerEnd {
    /// Bytes of the worker's error output kept, the last ones. A Python traceback of the worker's call depth
    /// is under 4 KiB, so this holds the traceback that ends the output, and a worker that writes without end
    /// cannot grow the app's memory.
    static let errorTailLimit = 8_192
    /// Frames kept from the end of a traceback, the innermost, where the failure is.
    static let framesKept = 3

    enum Exit: Equatable {
        case status(Int32)
        case signal(Int32)

        init(_ process: Process) {
            self = process.terminationReason == .uncaughtSignal
                ? .signal(process.terminationStatus) : .status(process.terminationStatus)
        }
    }

    var exit: Exit = .status(0)
    /// The worker sent its final event, a session or an error.
    var reportedResult = false
    /// Lines of standard output that were not a JSON object.
    var unreadLines = 0
    /// The worker was stopped for a line longer than `Authentication.outputLimit`.
    var overflowed = false
    var errorTail = Data()

    /// One sentence when the end was not the worker's normal one (a result reported, exit status 0, nothing on
    /// standard error, every line read), nil otherwise.
    var diagnostic: String? {
        let errors = Self.errorSummary(errorTail)
        guard !reportedResult || exit != .status(0) || unreadLines > 0 || overflowed || errors != nil else { return nil }
        var parts: [String] = []
        switch exit {
        case .status(let code): parts.append("The sign-in worker exited with status \(code)")
        case .signal(let number): parts.append("The sign-in worker was stopped by signal \(number)")
        }
        parts[0] += reportedResult ? " after reporting its result." : " without reporting a result."
        if overflowed { parts.append("It was stopped for a line longer than \(Authentication.outputLimit) bytes.") }
        if unreadLines > 0 { parts.append("Output lines that were not JSON objects, not read: \(unreadLines).") }
        if let errors { parts.append("Its error output: \(errors).") }
        return parts.joined(separator: " ")
    }

    /// The error output reduced to what the source code fixes: exception class names, and for traceback frames
    /// and warnings the file's name, the line number and the function's name. Exception messages, source lines,
    /// paths and every other line are dropped, because they can carry the values the worker handles, such as
    /// the password or the cookie. Each kept name must also match a narrow pattern. Nil for empty output.
    static func errorSummary(_ tail: Data) -> String? {
        var lines = String(decoding: tail, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: true)
        // A tail cut at the limit starts inside a line, which is not read.
        if tail.count >= errorTailLimit, !lines.isEmpty { lines.removeFirst() }
        guard !lines.isEmpty else { return nil }
        var exceptions: [String] = []
        var frames: [String] = []
        var warnings: [String] = []
        var dropped = 0
        // An exception's name is read only as the line that ends a traceback, after its frames. Between a frame and
        // that line Python prints only the frame's source line, which is code. So a line elsewhere that merely looks
        // like an exception's name, such as a printed value, is never kept.
        var inTraceback = false
        for line in lines.map(String.init) {
            if let match = line.firstMatch(of: frame) {
                frames.append(place(file: String(match.1), line: String(match.2)) + " in " + name(String(match.3)))
                inTraceback = true
            } else if let match = line.firstMatch(of: warning) {
                warnings.append(String(match.3) + " at " + place(file: String(match.1), line: String(match.2)))
            } else if inTraceback, !line.hasPrefix(" "),
                      let match = line.wholeMatch(of: exception) ?? line.prefixMatch(of: exceptionWithMessage) {
                exceptions.append(String(match.1))
                inTraceback = false
            } else {
                dropped += 1
            }
        }
        var parts: [String] = []
        if !exceptions.isEmpty { parts.append(exceptions.suffix(3).joined(separator: ", then ")) }
        if !frames.isEmpty { parts.append("innermost frames " + frames.suffix(framesKept).joined(separator: ", ")) }
        if !warnings.isEmpty { parts.append("warnings " + warnings.suffix(3).joined(separator: ", ")) }
        if dropped > 0 { parts.append("other lines not kept: \(dropped)") }
        return parts.joined(separator: "; ")
    }

    /// `  File "/path/kvpn_gateway.py", line 57, in sign_in`
    private static let frame = #/^\s*File "([^"]*)", line ([0-9]{1,6}), in (.*)$/#
    /// `/path/kvpn_sms.py:12: DeprecationWarning: message`
    private static let warning = #/^(.*):([0-9]{1,6}): ([A-Za-z_][A-Za-z0-9_]{0,63}Warning): /#
    /// A Python exception class, by the language's naming convention, alone or before its message.
    private static let exception = #/([A-Za-z_][A-Za-z0-9_.]{0,79}(?:Error|Exception|Interrupt|Exit|Warning|Iteration))/#
    private static let exceptionWithMessage = #/([A-Za-z_][A-Za-z0-9_.]{0,79}(?:Error|Exception|Interrupt|Exit|Warning|Iteration)): /#

    /// `kvpn_gateway.py:57`: the file's last path component only, or `?` when it is not a plain file name.
    private static func place(file: String, line: String) -> String {
        let base = (file as NSString).lastPathComponent
        return (base.wholeMatch(of: #/[A-Za-z0-9_.<>-]{1,64}/#) != nil ? base : "?") + ":" + line
    }

    /// A function's name, such as `sign_in` or `<module>`, or `?` when it is not one.
    private static func name(_ text: String) -> String {
        text.wholeMatch(of: #/[A-Za-z0-9_.<>]{1,64}/#) != nil ? text : "?"
    }
}
