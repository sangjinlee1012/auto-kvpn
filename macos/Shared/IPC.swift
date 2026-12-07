// Bounded local requests shared by the menu app, command client and root helper.
import Foundation
import Darwin

let helperRoot = "/Library/PrivilegedHelperTools/local.auto-kvpn"
let helperSocket = "/var/run/auto-kvpn-helper/control.sock"
let appSocket = NSHomeDirectory() + "/Library/Application Support/auto-kvpn/control.sock"
let maximumMessage = 16_384
/// Increment only when the helper request/status protocol becomes incompatible.
let helperProtocolVersion = 1

/// Fixed helper outcomes. A successful request is not proof that KAIST released the session slot.
enum LogoutOutcome: String {
    case succeeded
    case failed
    case forced
    case unconfirmed
    case timedOut
    case rejected
    case dnsFailed
    case connectionFailed
    case certificateRejected

    var title: String {
        switch self {
        case .succeeded: return "Logout request accepted"
        case .failed: return "Logout request failed"
        case .forced: return "Tunnel had to be stopped forcibly"
        case .unconfirmed: return "Logout result unavailable"
        case .timedOut: return "Logout request timed out"
        case .rejected: return "Logout response rejected"
        case .dnsFailed: return "Logout server name could not be resolved"
        case .connectionFailed: return "Logout connection failed"
        case .certificateRejected: return "Logout TLS verification failed"
        }
    }
}

/// A fixed outcome and, when observed, an HTTP status or Foundation URL error code.
struct LogoutResult: Equatable {
    enum Code: Equatable, Codable {
        case http(Int)
        case url(Int)

        var title: String {
            switch self {
            case .http(let code): return "HTTP \(code)"
            case .url(let code): return "URL error \(code)"
            }
        }
    }

    let outcome: LogoutOutcome
    let code: Code?

    init(_ outcome: LogoutOutcome, code: Code? = nil) {
        self.outcome = outcome
        self.code = code
    }

    /// Older helpers return the same outcome without a code.
    init?(helperStatus: [String: Any]) {
        guard let outcome = (helperStatus["logout"] as? String).flatMap(LogoutOutcome.init(rawValue:)) else { return nil }
        let http = helperStatus["logout_http_status"] as? Int
        let url = helperStatus["logout_url_error"] as? Int
        let code: Code?
        switch (http, url) {
        case (let http?, nil) where (100...599).contains(http): code = .http(http)
        case (nil, let url?) where Int32(exactly: url) != nil: code = .url(url)
        default: code = nil
        }
        self.init(outcome, code: code)
    }

    var helperFields: [String: Any] {
        var fields: [String: Any] = ["logout": outcome.rawValue]
        switch code {
        case .http(let status): fields["logout_http_status"] = status
        case .url(let error): fields["logout_url_error"] = error
        case nil: break
        }
        return fields
    }

    var title: String {
        guard let code else { return outcome.title }
        return "\(outcome.title) (\(code.title))"
    }
}

/// Sanitized network-script evidence. Stage describes what was happening, not a guessed cause.
struct HookFailure: Equatable, Codable {
    enum Stage: String, Codable { case setup, disconnect }
    enum Kind: String, Codable { case launch, exit, signal }
    let stage: Stage
    let kind: Kind
    /// errno for a recognized launch failure, otherwise the script's exit status or signal.
    let status: Int32?

    var title: String {
        let detail = status.map { kind == .launch ? " (errno \($0))" : " (\($0))" } ?? ""
        return "Network hook \(stage.rawValue): \(kind.rawValue) failure\(detail)"
    }

    /// OpenConnect prints strerror under LC_ALL=C. Retain only recognized OS codes, never raw text.
    static func launchError(in line: String) -> Int32? {
        let codes: [Int32] = [E2BIG, EACCES, EAGAIN, EBADF, EFAULT, EINTR, EINVAL, EIO, ELOOP,
                              EMFILE, ENAMETOOLONG, ENFILE, ENOENT, ENOEXEC, ENOMEM, ENOTDIR, EPERM]
        return codes.first { line.hasSuffix(": " + String(cString: strerror($0)).lowercased()) }
    }

    var helperFields: [String: Any] {
        var fields: [String: Any] = ["stage": stage.rawValue, "kind": kind.rawValue]
        if let status { fields["status"] = Int(status) }
        return fields
    }

    init(stage: Stage, kind: Kind, status: Int32? = nil) {
        self.stage = stage
        self.kind = kind
        self.status = status
    }

    init?(fields: [String: Any]) {
        guard let stage = (fields["stage"] as? String).flatMap(Stage.init(rawValue:)),
              let kind = (fields["kind"] as? String).flatMap(Kind.init(rawValue:)) else { return nil }
        self.init(stage: stage, kind: kind, status: (fields["status"] as? Int).flatMap(Int32.init(exactly:)))
    }
}

/// The helper's observed transport termination, independent of the subsequent HTTPS logout.
struct TransportStop: Equatable, Codable {
    enum Termination: String, Codable {
        case exit
        case signal
    }

    let seconds: TimeInterval
    let graceSignalSent: Bool
    let termination: Termination
    let status: Int32
    let hookFailure: HookFailure?

    init(seconds: TimeInterval, graceSignalSent: Bool, termination: Termination, status: Int32, hookFailure: HookFailure? = nil) {
        self.seconds = seconds
        self.graceSignalSent = graceSignalSent
        self.termination = termination
        self.status = status
        self.hookFailure = hookFailure
    }

    /// This diagnostic is optional on helper status, including responses from an older helper.
    init?(helperStatus: [String: Any]) {
        guard let stop = helperStatus["transport_stop"] as? [String: Any],
              let seconds = stop["seconds"] as? Double, seconds.isFinite, seconds >= 0,
              let graceSignalSent = stop["grace_signal_sent"] as? Bool,
              let termination = (stop["termination"] as? String).flatMap(Termination.init(rawValue:)),
              let status = (stop["status"] as? Int).flatMap(Int32.init(exactly:)) else { return nil }
        self.init(seconds: seconds, graceSignalSent: graceSignalSent, termination: termination, status: status,
                  hookFailure: (stop["hook_failure"] as? [String: Any]).flatMap(HookFailure.init(fields:)))
    }

    var helperFields: [String: Any] {
        var fields: [String: Any] = ["seconds": seconds, "grace_signal_sent": graceSignalSent, "termination": termination.rawValue, "status": Int(status)]
        if let hookFailure { fields["hook_failure"] = hookFailure.helperFields }
        return fields
    }
}

/// A missing or mismatched protocol is an incompatible installation, not a stopped tunnel.
func isHelperStatus(_ value: [String: Any]) -> Bool {
    value["error"] == nil && value["protocol"] as? Int == helperProtocolVersion &&
        value["running"] is Bool && value["session_available"] is Bool &&
        ["stopped", "stopping", "connecting", "connected", "recovering"].contains(value["phase"] as? String ?? "")
}

enum KVPNError: Error, LocalizedError {
    case message(String)
    case networkUnavailable
    var errorDescription: String? {
        if case .message(let value) = self { return value }
        return "The VPN gateway has no usable physical-network route yet."
    }
}

func socketAddress(_ path: String) throws -> sockaddr_un {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    let bytes = Array(path.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
        throw KVPNError.message("Local socket path is too long.")
    }
    withUnsafeMutableBytes(of: &address.sun_path) { target in target.copyBytes(from: bytes) }
    return address
}

func withSocketAddress<T>(_ address: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
    }
}

/// Keeps the socket out of child processes such as OpenConnect, bounds each read and write to ten seconds,
/// and turns a closed peer into an error instead of SIGPIPE.
func configureSocket(_ fd: Int32) throws {
    var timeout = timeval(tv_sec: 10, tv_usec: 0)
    var enabled: Int32 = 1
    guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
          setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0,
          setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout))) == 0,
          setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0 else {
        throw KVPNError.message("Cannot configure a local socket.")
    }
}

func sendJSON(_ object: [String: Any], to fd: Int32) throws {
    var data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    data.append(10)
    guard data.count <= maximumMessage else { throw KVPNError.message("Request is too large.") }
    try data.withUnsafeBytes { bytes in
        var sent = 0
        while sent < bytes.count {
            let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: sent), bytes.count - sent)
            guard count > 0 else { throw KVPNError.message("Local service did not accept the request.") }
            sent += count
        }
    }
}

/// Wait at most `timeout` seconds for one newline-terminated JSON object.
func receiveJSON(from fd: Int32, timeout: TimeInterval = 10) throws -> [String: Any] {
    let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1e9)
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 1024)
    while data.count <= maximumMessage {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now < deadline else { throw KVPNError.message("Local request timed out.") }
        let remaining = deadline - now
        var timeout = timeval(tv_sec: Int(remaining / 1_000_000_000), tv_usec: Int32(max(1, (remaining % 1_000_000_000) / 1000)))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        let count = Darwin.read(fd, &buffer, buffer.count)
        guard count > 0 else { throw KVPNError.message("Local service did not respond.") }
        data.append(contentsOf: buffer.prefix(count))
        if let newline = data.firstIndex(of: 10) {
            guard newline <= maximumMessage,
                  let result = try JSONSerialization.jsonObject(with: data.prefix(upTo: newline)) as? [String: Any] else {
                throw KVPNError.message("Invalid local service response.")
            }
            return result
        }
    }
    throw KVPNError.message("Request is too large.")
}

/// Send one request and wait at most `timeout` seconds for its reply.
func request(_ path: String, _ body: [String: Any], timeout: TimeInterval = 10) throws -> [String: Any] {
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw KVPNError.message("Cannot create local socket.") }
    defer { Darwin.close(fd) }
    try configureSocket(fd)
    var address = try socketAddress(path)
    guard withSocketAddress(&address, { Darwin.connect(fd, $0, $1) }) == 0 else {
        throw KVPNError.message("Service is unavailable. Open Auto KVPN and check installation.")
    }
    var peer: uid_t = 0
    var group: gid_t = 0
    let expected: uid_t = path == helperSocket ? 0 : getuid()
    guard getpeereid(fd, &peer, &group) == 0, peer == expected else {
        throw KVPNError.message("Local service has an unexpected owner.")
    }
    try sendJSON(body, to: fd)
    return try receiveJSON(from: fd, timeout: timeout)
}

/// Serves a few clients at once, so a status request never waits behind a slow request such as a
/// network hook that is installing routes. Handlers must be safe to call from several threads.
final class LocalServer {
    static let concurrentClients = 4

    private var descriptor: Int32 = -1
    private let acceptor = DispatchQueue(label: "local.auto-kvpn.socket")
    private let workers = DispatchQueue(label: "local.auto-kvpn.requests", attributes: .concurrent)
    private let slots = DispatchSemaphore(value: LocalServer.concurrentClients)

    func start(path: String, owner: uid_t, handler: @escaping ([String: Any], uid_t) -> [String: Any]) throws {
        let directory = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(directory, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == geteuid(), chmod(directory, geteuid() == 0 ? 0o711 : 0o700) == 0 else {
            throw KVPNError.message("Cannot protect local service directory.")
        }
        // The parent directory is private and was provisioned by the installer.
        unlink(path)
        descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0, fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else {
            throw KVPNError.message("Cannot create local service.")
        }
        var address = try socketAddress(path)
        guard withSocketAddress(&address, { Darwin.bind(descriptor, $0, $1) }) == 0,
              chown(path, owner, gid_t.max) == 0, chmod(path, 0o600) == 0,
              listen(descriptor, 8) == 0 else {
            throw KVPNError.message("Cannot bind local service.")
        }
        acceptor.async { [self] in
            while true {
                slots.wait()
                let client = accept(descriptor, nil, nil)
                if client < 0 { slots.signal(); continue }
                workers.async { [self] in
                    defer {
                        Darwin.close(client)
                        slots.signal()
                    }
                    serve(client, owner: owner, handler: handler)
                }
            }
        }
    }

    private func serve(_ client: Int32, owner: uid_t, handler: ([String: Any], uid_t) -> [String: Any]) {
        guard (try? configureSocket(client)) != nil else { return }
        var user: uid_t = 0
        var group: gid_t = 0
        guard getpeereid(client, &user, &group) == 0 && (user == owner || (geteuid() == 0 && user == 0)) else { return }
        do {
            let incoming = try receiveJSON(from: client)
            try sendJSON(handler(incoming, user), to: client)
        } catch {
            try? sendJSON(["error": "Invalid or incomplete request."], to: client)
        }
    }
}

// Only fixed executable paths and argument arrays are used. No shell is involved.
@discardableResult
func execute(_ path: String, _ arguments: [String], input: Data? = nil, timeout: TimeInterval = 5) throws -> (Int32, String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = arguments
    process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    let pipe = Pipe()
    process.standardInput = pipe
    try process.run()
    let watchdog = DispatchWorkItem {
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
    defer {
        watchdog.cancel()
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }
    if let input { try pipe.fileHandleForWriting.write(contentsOf: input) }
    try? pipe.fileHandleForWriting.close()
    var data = Data()
    // Keep a bounded diagnostic prefix while draining the pipe so a verbose child cannot block.
    while let chunk = try output.fileHandleForReading.read(upToCount: 4096), !chunk.isEmpty {
        if data.count < 65_536 { data.append(chunk.prefix(65_536 - data.count)) }
    }
    process.waitUntilExit()
    if process.terminationReason == .uncaughtSignal && process.terminationStatus == SIGKILL {
        throw KVPNError.message("A system network command timed out.")
    }
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}
