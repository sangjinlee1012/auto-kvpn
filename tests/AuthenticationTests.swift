// Worker lifecycle checks use private local children and synthetic credentials. No network or Keychain access.
import Foundation
import Testing
@testable import KVPNCore

struct AuthenticationTests {
    @Test @MainActor func cancellingAnUnresponsiveWorkerAllowsTheNextAttemptToDeliverEvents() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ready = folder.appendingPathComponent("ready")
        var launches = 0
        let worker = Authentication { child in
            launches += 1
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = launches == 1
                ? ["-c", "trap '' TERM; IFS= read -r line; : > \"$1\"; while :; do /bin/sleep 0.02; done", "auth-test", ready.path]
                : ["-c", "IFS= read -r line; printf '%s\\n' '{\"event\":\"fixture-result\"}'"]
        }
        defer { worker.cancel() }
        let settings = AccountSettings(username: "synthetic")
        try worker.start(settings: settings, password: "fixture-secret", expiresAt: Date().addingTimeInterval(30)) { _ in
            Issue.record("A cancelled worker must not deliver events to its old attempt.")
        }
        let readyBy = Date().addingTimeInterval(2)
        while !FileManager.default.fileExists(atPath: ready.path), Date() < readyBy {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        try #require(FileManager.default.fileExists(atPath: ready.path))
        worker.cancel()
        var received = false
        try worker.start(settings: settings, password: "fixture-secret", expiresAt: Date().addingTimeInterval(30)) { event in
            if event["event"] as? String == "fixture-result" { received = true }
        }
        let receivedBy = Date().addingTimeInterval(3)
        while !received, Date() < receivedBy { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(received)
        #expect(launches == 2)
    }

    @Test func launchFailureDoesNotLeaveAnAuthenticationOwnerBehind() {
        let worker = Authentication { child in
            child.executableURL = URL(fileURLWithPath: "/nonexistent-auto-kvpn-test-worker")
        }
        for _ in 0..<2 {
            do {
                try worker.start(settings: AccountSettings(username: "synthetic"), password: "fixture-secret",
                                 expiresAt: Date().addingTimeInterval(30)) { _ in }
                Issue.record("The missing worker must not start.")
            } catch {
                #expect(!error.localizedDescription.contains("already running"))
            }
        }
    }

    /// The request line carries the Automatic SMS setting, with exactly the keys `auth_worker.py` accepts.
    /// Checks RDY-1.
    @Test func theWorkerRequestCarriesTheAutomaticSMSSetting() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let request = folder.appendingPathComponent("request")
        let worker = Authentication { child in
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", "IFS= read -r line; printf '%s' \"$line\" > \"$1\"", "auth-test", request.path]
        }
        defer { worker.cancel() }
        var settings = AccountSettings(username: "synthetic")
        settings.automaticSMS = false
        try worker.start(settings: settings, password: "fixture-secret", expiresAt: Date().addingTimeInterval(30)) { _ in }
        let writtenBy = Date().addingTimeInterval(3)
        while (try? Data(contentsOf: request))?.isEmpty ?? true, Date() < writtenBy {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let value = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: request)) as? [String: Any])
        #expect(Set(value.keys) == ["username", "password", "realm", "expires_at", "automatic_sms"])
        #expect(value["automatic_sms"] as? Bool == false)
    }
}
