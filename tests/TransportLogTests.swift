// The transport log keeps diagnostics and drops secrets, within a fixed size. Files go to a temporary folder.
import Foundation
import Testing
@testable import KVPNCore

struct TransportLogTests {
    func temporaryLog() throws -> (URL, String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return (folder, folder.appendingPathComponent("logs/transport.log").path)
    }

    /// Look-alike secrets in the forms OpenConnect, HTTP and SMS text use. None may reach the log.
    /// Checks PRG-5.
    @Test(arguments: [
        ("Got cookie DSID=0a1b2c3d4e5f60718293a4b5c6d7e8f9; path=/; secure", "0a1b2c3d4e5f60718293a4b5c6d7e8f9"),
        ("Sending DSID synthetic-cookie-7f3a9c2e to the gateway", "synthetic-cookie-7f3a9c2e"),
        ("POST /dana-na/auth/url_default/login.cgi username=student01&password=hunter2", "student01"),
        ("POST /dana-na/auth/url_default/login.cgi username=student01&password=hunter2", "hunter2"),
        ("Login: student01", "student01"),
        ("SMS code: 482913", "482913"),
        ("Verification code 482913 sent to 010-1234-5678", "482913"),
        ("Verification code 482913 sent to 010-1234-5678", "1234-5678"),
        ("Phone +82 10 1234 5678 is registered", "1234 5678"),
        ("Mobile 01012345678", "01012345678"),
        ("Reply to someone.else@kaist.ac.kr", "someone.else"),
        ("Authorization: Bearer eyJhbGciOiJIUzI1NiJ9xYz", "eyJhbGciOiJIUzI1NiJ9xYz"),
        ("Set-Cookie: DSSignInURL=/; DSFirstAccess=1765080000", "1765080000")
    ])
    func secretsAreRemoved(line: String, secret: String) {
        #expect(!TransportLog.redact(line, secrets: ["synthetic-cookie-7f3a9c2e"]).contains(secret))
    }

    /// OpenConnect's ordinary diagnostics, which the log exists to keep. The server's address is kept in either
    /// family, as OpenConnect writes it, so a log from an IPv6-only network shows which address was reached.
    @Test(arguments: [
        "Connected to 192.0.2.80:443",
        "Connected to [64:ff9b::8ff8:75a5]:443",
        "Connected to [2001:db8:85a3:8d3:1319:8a2e:370:7348]:443",
        "Attempting to connect to server [2001:db8:85a3:8d3:1319:8a2e:370:7348]:443",
        "SSL negotiation with kvpn.kaist.ac.kr",
        "ESP session established with server",
        "Configured as 198.51.100.204, with SSL connected and ESP established",
        "Session authentication will expire at Sun Dec  7 11:22:05 2026",
        "Failed to reconnect to host kvpn.kaist.ac.kr: Operation timed out",
        "Script '/Library/PrivilegedHelperTools/local.auto-kvpn/AutoKVPNHelper --network-hook' returned error 1",
        "Configured utun7 with 46 split-tunnel routes and DNS in 0.84 s."
    ])
    func diagnosticsAreKept(line: String) {
        #expect(TransportLog.redact(line, secrets: ["synthetic-cookie-7f3a9c2e"]) == line)
    }

    /// Checks PRG-7.
    @Test func theLogRotatesOnceAndCutsLongLines() throws {
        let (folder, path) = try temporaryLog()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = TransportLog(path: path, rotationSize: 10_000)
        for index in 0..<400 { log.record("Line \(index) " + String(repeating: "x", count: 80)) }
        log.record(String(repeating: "y", count: 2_000))
        let current = try Data(contentsOf: URL(fileURLWithPath: path))
        let previous = try Data(contentsOf: URL(fileURLWithPath: path + ".1"))
        #expect(current.count <= 10_000)
        #expect(previous.count <= 10_000)
        #expect(!FileManager.default.fileExists(atPath: path + ".2"))
        let lines = String(decoding: current, as: UTF8.self).split(separator: "\n")
        #expect(lines.allSatisfy { $0.utf8.count < 512 })
        #expect(lines.last?.hasSuffix("yyyy") == true)
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        #expect(mode == 0o640)
    }

    /// Checks PRG-5.
    @Test func theHelperLogsTransportOutputWithoutItsCookie() async throws {
        let (folder, path) = try temporaryLog()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cookie = "synthetic-cookie-7f3a9c2e"
        let helper = Helper(network: NetworkConfiguration(system: SimulatedKernel()), stopGrace: 0.1, log: TransportLog(path: path),
                            logOut: { _, complete in complete(LogoutResult(.succeeded)) }) { child in
            // Echo the cookie OpenConnect receives on standard input, then a routine line.
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", "read line; echo \"Using $line\" >&2; echo 'ESP session established with server' >&2; exec /bin/sleep 10"]
            try child.run()
        }
        _ = helper.reply(.start(.synthetic(cookie)))
        var text = ""
        _ = try await eventually {
            text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            return text.contains("ESP session established")
        }
        _ = helper.reply(.stop)
        #expect(text.contains("openconnect: ESP session established with server"))
        #expect(text.contains("openconnect: Using DSID="))
        #expect(!text.contains(cookie))
    }
}
