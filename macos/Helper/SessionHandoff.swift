// The VPN session one helper leaves to the helper that replaces it during an upgrade or reinstall, so the
// installer does not log out a working session and the next connection needs no new SMS code.
import Foundation
import Darwin

/// A KAIST session cookie with the times the helper reports for it.
struct HandedOverSession: Equatable {
    let cookie: String
    let startedAt: Date
    let expires: Date
}

/// A root-only file that holds one handed-over session between two helper processes. The next helper reads
/// and deletes it at start. Anything unsafe, stale, expired or malformed is deleted and ignored.
struct SessionHandoff {
    /// In the helper's run folder, which uninstall removes.
    static let systemPath = "/var/run/auto-kvpn-helper/session.json"
    /// The installer starts the new helper within seconds. A file older than this is not trusted.
    static let maximumAge: TimeInterval = 600
    static let maximumSize = 4096

    let path: String
    /// When this Mac last started. A file written before then belongs to an earlier boot and is ignored,
    /// whether or not the system cleared the run folder.
    let bootTime: () -> Date

    init(path: String = SessionHandoff.systemPath, bootTime: @escaping () -> Date = SessionHandoff.systemBootTime) {
        self.path = path
        self.bootTime = bootTime
    }

    /// Write the session for the next helper, readable only by this process's user.
    func save(_ session: HandedOverSession, at time: Date = Date()) throws {
        let value: [String: Any] = ["cookie": session.cookie, "started_at": session.startedAt.timeIntervalSince1970,
                                    "expires_at": session.expires.timeIntervalSince1970, "written_at": time.timeIntervalSince1970]
        let data = try JSONSerialization.data(withJSONObject: value)
        discard()
        let file = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw KVPNError.message("The session could not be kept for the next helper.") }
        defer { close(file) }
        let written = data.withUnsafeBytes { write(file, $0.baseAddress, $0.count) }
        guard fchmod(file, 0o600) == 0, written == data.count, fsync(file) == 0 else {
            discard()
            throw KVPNError.message("The session could not be kept for the next helper.")
        }
    }

    /// Read and delete the handed-over session. Returns nil when there is none to adopt.
    func take(at time: Date = Date()) -> HandedOverSession? {
        let file = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        defer { discard() }
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(),
              info.st_mode & 0o077 == 0, info.st_size <= Self.maximumSize else { return nil }
        var bytes = [UInt8](repeating: 0, count: Self.maximumSize)
        let count = bytes.withUnsafeMutableBytes { read(file, $0.baseAddress, $0.count) }
        guard count > 0,
              let value = try? JSONSerialization.jsonObject(with: Data(bytes.prefix(count))) as? [String: Any],
              Set(value.keys) == ["cookie", "started_at", "expires_at", "written_at"],
              let cookie = value["cookie"] as? String, validCookie(cookie),
              let started = value["started_at"] as? Double, let expires = value["expires_at"] as? Double,
              let written = value["written_at"] as? Double else { return nil }
        let now = time.timeIntervalSince1970
        // The same bounds as a session the app hands to the helper: at most ten hours, not yet expired.
        guard written >= bootTime().timeIntervalSince1970, written <= now, now - written <= Self.maximumAge,
              started <= now, expires > now, expires - started <= 36_000 else { return nil }
        return HandedOverSession(cookie: cookie, startedAt: Date(timeIntervalSince1970: started),
                                 expires: Date(timeIntervalSince1970: expires))
    }

    /// Delete the file, for example when an explicit Stop ends the session it holds.
    func discard() { unlink(path) }

    static func systemBootTime() -> Date {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        var name: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        // If the boot time cannot be read, no file is old enough to be refused for it. The age limit still holds.
        guard sysctl(&name, 2, &boot, &size, nil, 0) == 0 else { return .distantPast }
        return Date(timeIntervalSince1970: Double(boot.tv_sec) + Double(boot.tv_usec) / 1_000_000)
    }
}
