// Bounded local sockets and their framing, shared by the menu app, command client and root helper. Each
// message is one line of JSON of at most 16 KiB. The helper's messages are typed in HelperProtocol.swift.
import Foundation
import Darwin

/// The installed helper's root-owned folder, with its runtime, sandbox profile and system roots.
let helperRoot = "/Library/PrivilegedHelperTools/local.auto-kvpn"
/// The helper's socket. Only root may own it.
let helperSocket = "/var/run/auto-kvpn-helper/control.sock"
/// The app's socket for the `auto-kvpn` command. Only this user may own it.
let appSocket = NSHomeDirectory() + "/Library/Application Support/auto-kvpn/control.sock"
/// The longest message either socket carries, in bytes, its newline included.
let maximumMessage = 16_384

/// Runs the kills that end overdue child processes. A serial queue of its own always gets a thread, whereas the
/// shared global queues wait while the process's busy threads fill every CPU, which would let a timeout pass
/// unenforced. Work on it never blocks, so each kill runs at its deadline.
let processDeadlines = DispatchQueue(label: "local.auto-kvpn.process-deadlines")

/// A failure with a sentence for the person, or a missing physical route to the VPN server.
enum KVPNError: Error, LocalizedError {
    case message(String)
    case networkUnavailable
    var errorDescription: String? {
        if case .message(let value) = self { return value }
        return "The KVPN server has no usable route over the physical network yet."
    }
}

/// The Unix socket address of `path`. Throws when the path is too long for one.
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

/// Calls `body` with `address` as the generic socket address that bind(2) and connect(2) take.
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

/// Write one message and its terminating newline.
func sendLine(_ message: Data, to fd: Int32) throws {
    var data = message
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

/// Wait at most `timeout` seconds for one newline-terminated message, returned without its newline.
func receiveLine(from fd: Int32, timeout: TimeInterval = 10) throws -> Data {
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
            guard newline <= maximumMessage else { break }
            return data.prefix(upTo: newline)
        }
    }
    throw KVPNError.message("Request is too large.")
}

/// Send one message to the local service at `path` and wait at most `timeout` seconds for its reply. The
/// helper's socket must belong to root and the app's to this user.
func exchange(_ path: String, _ message: Data, timeout: TimeInterval = 10) throws -> Data {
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
    try sendLine(message, to: fd)
    return try receiveLine(from: fd, timeout: timeout)
}

/// One JSON object request to the app's command socket. The command protocol is untyped JSON.
func request(_ path: String, _ body: [String: Any], timeout: TimeInterval = 10) throws -> [String: Any] {
    let reply = try exchange(path, try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]), timeout: timeout)
    guard let result = try JSONSerialization.jsonObject(with: reply) as? [String: Any] else {
        throw KVPNError.message("Invalid local service response.")
    }
    return result
}

/// Serves a few clients at once, so a status request never waits behind a slow request such as a
/// network hook that is installing routes. Each client gets a thread of its own rather than a shared queue's,
/// because the shared queues wait while other busy threads fill every CPU. Handlers must be safe to call from
/// several threads.
final class LocalServer {
    static let concurrentClients = 4

    private var descriptor: Int32 = -1
    private let acceptor = DispatchQueue(label: "local.auto-kvpn.socket")
    private let slots = DispatchSemaphore(value: LocalServer.concurrentClients)

    /// `handler` receives each request line, or nil when none could be read in time, and returns the reply line.
    func start(path: String, owner: uid_t, handler: @escaping (Data?, uid_t) -> Data) throws {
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
                Thread.detachNewThread { [self] in
                    defer {
                        Darwin.close(client)
                        slots.signal()
                    }
                    serve(client, owner: owner, handler: handler)
                }
            }
        }
    }

    private func serve(_ client: Int32, owner: uid_t, handler: (Data?, uid_t) -> Data) {
        guard (try? configureSocket(client)) != nil else { return }
        var user: uid_t = 0
        var group: gid_t = 0
        guard getpeereid(client, &user, &group) == 0 && (user == owner || (geteuid() == 0 && user == 0)) else { return }
        try? sendLine(handler(try? receiveLine(from: client), user), to: client)
    }
}

/// Runs the program at `path` with `arguments`, no shell involved, and returns its exit status and at most 64 KiB of
/// its output. It is killed after `timeout` seconds. Only fixed executable paths and argument arrays are used.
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
    processDeadlines.asyncAfter(deadline: .now() + timeout, execute: watchdog)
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
