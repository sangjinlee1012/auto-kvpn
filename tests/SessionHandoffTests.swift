// An upgrade or reinstall keeps the VPN session: the old helper leaves it to the new one instead of logging
// it out. Files go to a temporary folder. The transport is a sleeping child and the kernel is simulated.
import Foundation
import Darwin
import Testing
@testable import KVPNCore

final class HandoffFixture {
    static let cookie = "synthetic-cookie-7f3a9c2e"
    let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("h" + UUID().uuidString.prefix(8))
    let kernel = SimulatedKernel()
    var logouts: [String] = []
    /// When the simulated Mac started.
    var bootedAgo: TimeInterval = 3600
    private let lock = NSLock()

    init() { try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    var path: String { folder.appendingPathComponent("session.json").path }
    var handoff: SessionHandoff {
        let booted = Date(timeIntervalSinceNow: -bootedAgo)
        return SessionHandoff(path: path, bootTime: { booted })
    }

    /// A helper whose transport writes what it reads on standard input to `stdin`, then sleeps.
    func helper() -> Helper {
        let input = folder.appendingPathComponent("stdin").path
        return Helper(network: NetworkConfiguration(system: kernel), stopGrace: 0.1, handoff: handoff,
                      logOut: { [self] cookie, complete in
                          lock.lock()
                          logouts.append(cookie)
                          lock.unlock()
                          complete(LogoutResult(.succeeded))
                      }) { child in
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", "read line; printf '%s' \"$line\" > '\(input)'; exec /bin/sleep 30"]
            try child.run()
        }
    }

    func start(_ helper: Helper) -> [String: Any] {
        helper.handle(["operation": "start", "cookie": Self.cookie, "lifetime": 36000.0], peer: 501)
    }

    /// The SIGTERM path, without ending the test process.
    func shutDown(_ helper: Helper) throws {
        let finished = DispatchSemaphore(value: 0)
        helper.shutdown { finished.signal() }
        try #require(finished.wait(timeout: .now() + 10) == .success)
    }

    var loggedOut: [String] {
        lock.lock()
        defer { lock.unlock() }
        return logouts
    }

    func transportInput(within seconds: TimeInterval = 3) -> String {
        let deadline = Date().addingTimeInterval(seconds)
        var text = ""
        repeat {
            Thread.sleep(forTimeInterval: 0.02)
            text = (try? String(contentsOfFile: folder.appendingPathComponent("stdin").path, encoding: .utf8)) ?? ""
        } while text.isEmpty && Date() < deadline
        return text
    }
}

struct SessionHandoffTests {
    @Test func anUpgradeKeepsTheSessionAndTheNextHelperResumesIt() throws {
        let fixture = HandoffFixture()
        let old = fixture.helper()
        let started = fixture.start(old)
        #expect(fixture.transportInput() == "DSID=" + HandoffFixture.cookie)
        let reply = old.handle(["operation": "handover"], peer: 0)
        #expect(reply["error"] == nil)
        let mode = try FileManager.default.attributesOfItem(atPath: fixture.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        try fixture.shutDown(old)
        #expect(fixture.loggedOut.isEmpty)

        try FileManager.default.removeItem(at: fixture.folder.appendingPathComponent("stdin"))
        let new = fixture.helper()
        let adopted = new.handle(["operation": "status"], peer: 501)
        #expect(!FileManager.default.fileExists(atPath: fixture.path))
        #expect(adopted["session_available"] as? Bool == true)
        #expect(adopted["running"] as? Bool == false)
        let expiry = try #require(started["expires_at"] as? Double)
        let start = try #require(started["session_started_at"] as? Double)
        #expect(abs((adopted["expires_at"] as? Double ?? 0) - expiry) < 0.001)
        #expect(abs((adopted["session_started_at"] as? Double ?? 0) - start) < 0.001)
        _ = new.handle(["operation": "resume"], peer: 501)
        #expect(fixture.transportInput() == "DSID=" + HandoffFixture.cookie)

        // An explicit Disconnect still logs out, now the adopted session.
        _ = new.handle(["operation": "stop"], peer: 501)
        let deadline = Date().addingTimeInterval(3)
        while fixture.loggedOut.isEmpty && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        #expect(fixture.loggedOut == [HandoffFixture.cookie])
    }

    /// Restart and removal of the Mac stop the helper without a hand-over. The session is logged out as before.
    @Test func withoutAHandOverShutdownLogsTheSessionOut() throws {
        let fixture = HandoffFixture()
        let helper = fixture.helper()
        _ = fixture.start(helper)
        #expect(!fixture.transportInput().isEmpty)
        try fixture.shutDown(helper)
        #expect(fixture.loggedOut == [HandoffFixture.cookie])
        #expect(!FileManager.default.fileExists(atPath: fixture.path))
    }

    @Test func anExplicitStopAfterAHandOverLogsOutAndDiscardsTheKeptSession() throws {
        let fixture = HandoffFixture()
        let helper = fixture.helper()
        _ = fixture.start(helper)
        #expect(!fixture.transportInput().isEmpty)
        _ = helper.handle(["operation": "handover"], peer: 0)
        _ = helper.handle(["operation": "stop"], peer: 501)
        try fixture.shutDown(helper)
        #expect(fixture.loggedOut == [HandoffFixture.cookie])
        #expect(!FileManager.default.fileExists(atPath: fixture.path))
    }

    @Test func onlyRootCanHandOverTheSession() {
        let fixture = HandoffFixture()
        let helper = fixture.helper()
        _ = fixture.start(helper)
        defer { _ = helper.handle(["operation": "stop"], peer: 501) }
        #expect(helper.handle(["operation": "handover"], peer: 501)["error"] != nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.path))
    }

    /// The file the next helper adopts, written independently of `save`.
    func write(_ value: [String: Any], to path: String, mode: mode_t = 0o600) throws {
        let data = try JSONSerialization.data(withJSONObject: value)
        try #require(FileManager.default.createFile(atPath: path, contents: data))
        try #require(chmod(path, mode) == 0)
    }

    func kept(writtenAgo: TimeInterval = 5, startedAgo: TimeInterval = 600, expiresIn: TimeInterval = 35_000) -> [String: Any] {
        let now = Date().timeIntervalSince1970
        return ["cookie": HandoffFixture.cookie, "started_at": now - startedAgo, "expires_at": now + expiresIn,
                "written_at": now - writtenAgo]
    }

    @Test func aRecentSessionFromThisBootIsAdoptedOnce() throws {
        let fixture = HandoffFixture()
        let value = kept()
        try write(value, to: fixture.path)
        let session = try #require(fixture.handoff.take())
        #expect(session.cookie == HandoffFixture.cookie)
        #expect(abs(session.startedAt.timeIntervalSince1970 - (value["started_at"] as! Double)) < 0.001)
        #expect(abs(session.expires.timeIntervalSince1970 - (value["expires_at"] as! Double)) < 0.001)
        #expect(fixture.handoff.take() == nil)
    }

    @Test(arguments: ["before boot", "older than ten minutes", "expired", "longer than ten hours", "readable by others",
                      "symbolic link", "malformed", "unexpected field", "invalid cookie"])
    func anUnsafeOrStaleSessionIsDeletedAndIgnored(case name: String) throws {
        let fixture = HandoffFixture()
        let path = fixture.path
        switch name {
        case "before boot":
            fixture.bootedAgo = 5
            try write(kept(writtenAgo: 10), to: path)
        case "older than ten minutes": try write(kept(writtenAgo: 601), to: path)
        case "expired": try write(kept(expiresIn: -1), to: path)
        case "longer than ten hours": try write(kept(startedAgo: 1000, expiresIn: 35_001), to: path)
        case "readable by others": try write(kept(), to: path, mode: 0o640)
        case "symbolic link":
            let target = fixture.folder.appendingPathComponent("target").path
            try write(kept(), to: target)
            try FileManager.default.createSymbolicLink(atPath: path, withDestinationPath: target)
        case "malformed": try #require(FileManager.default.createFile(atPath: path, contents: Data("{\"cookie\":".utf8)))
        case "unexpected field": try write(kept().merging(["user": "student01"]) { $1 }, to: path)
        default: try write(kept().merging(["cookie": "short"]) { $1 }, to: path)
        }
        #expect(fixture.handoff.take() == nil)
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) == nil)
        #expect(!FileManager.default.fileExists(atPath: path))
    }
}
