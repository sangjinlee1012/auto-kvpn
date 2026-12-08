// A bounded, redacted record of what OpenConnect and the helper's network changes did, so a failure can be
// diagnosed after the fact. It never holds a cookie, code, password, user name or phone number.
import Foundation
import Darwin

/// The redacted transport log at `systemPath`, rotated at a fixed size.
final class TransportLog {
    /// Root writes it. Members of the admin group, which includes the Mac's administrators, can read it.
    static let systemPath = "/Library/Logs/auto-kvpn/transport.log"
    /// Each entry is cut to this many bytes of UTF-8, including its timestamp.
    static let lineLimit = 512

    private let path: String
    /// At this size the file moves to `<path>.1`, replacing an older one. Both files together stay below twice this.
    private let rotationSize: Int
    private let lock = NSLock()
    private let formatter = ISO8601DateFormatter()

    init(path: String = TransportLog.systemPath, rotationSize: Int = 1_048_576) {
        self.path = path
        self.rotationSize = rotationSize
    }

    /// Append one redacted line. `secrets` are exact values to remove wherever they appear, such as the
    /// session cookie. A write failure is ignored: diagnostics must never stop the transport.
    func record(_ line: String, secrets: [String] = []) {
        var entry = formatter.string(from: Date()) + " " + Self.redact(line, secrets: secrets)
        entry = entry.replacingOccurrences(of: "\n", with: " ")
        var bytes = Array(entry.utf8.prefix(Self.lineLimit - 1))
        while !bytes.isEmpty && String(bytes: bytes, encoding: .utf8) == nil { bytes.removeLast() }
        bytes.append(10)
        lock.lock()
        defer { lock.unlock() }
        let directory = (path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o755])
        var info = stat()
        if stat(path, &info) == 0, Int(info.st_size) + bytes.count > rotationSize { rename(path, path + ".1") }
        let file = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o640)
        guard file >= 0 else { return }
        defer { close(file) }
        // The admin group (gid 80) reads the log without sudo. Other users cannot.
        if geteuid() == 0 { _ = fchown(file, 0, 80) }
        _ = fchmod(file, 0o640)
        _ = bytes.withUnsafeBytes { write(file, $0.baseAddress, $0.count) }
    }

    /// Patterns that can carry a secret in OpenConnect or HTTP diagnostics, with their replacements.
    /// Over-redaction is accepted: a lost digit run costs less than a leaked code.
    private static let rules: [(NSRegularExpression, String)] = [
        // A value after a key that names a credential, a session or a person.
        (#"(?i)\b(set-cookie|cookie|dsid|dssignin|dsfirstaccess|dslastaccess|webvpn|token|session|sessid|sid|"#
            + #"password|passwd|pass|secret|authorization|auth|username|user|login|account|realm|otp|code|sms|phone|mobile|email)"#
            + #"\b(\s*[:=]\s*)\S+"#, "$1$2[redacted]"),
        (#"(?i)[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, "[email]"),
        // Phone numbers written in groups, such as 010-1234-5678 or +82 10 1234 5678.
        (#"\+?\b\d{1,4}(?:[ -]\d{2,4}){1,2}[ -]\d{4}\b"#, "[number]"),
        // Verification codes, phone numbers without separators and other long digit runs.
        (#"\b\d{6,}\b"#, "[number]"),
        // Cookie-like tokens: long runs that mix letters and digits.
        (#"(?=[A-Za-z0-9+/_=-]*[0-9])(?=[A-Za-z0-9+/_=-]*[A-Za-z])[A-Za-z0-9+/_=-]{16,}"#, "[token]")
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    static func redact(_ line: String, secrets: [String]) -> String {
        var text = line
        for secret in secrets where secret.count >= 4 { text = text.replacingOccurrences(of: secret, with: "[secret]") }
        for (expression, replacement) in rules {
            text = expression.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: replacement)
        }
        return text
    }
}
