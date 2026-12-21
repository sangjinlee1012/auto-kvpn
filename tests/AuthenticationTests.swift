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
        try worker.start(settings: settings, password: "fixture-secret", expiresAt: Date().addingTimeInterval(30), event: { _ in
            Issue.record("A cancelled worker must not deliver events to its old attempt.")
        }, note: { _ in Issue.record("A cancelled worker must not note its end.") })
        try #require(try await eventually { FileManager.default.fileExists(atPath: ready.path) })
        worker.cancel()
        var received = false
        try worker.start(settings: settings, password: "fixture-secret", expiresAt: Date().addingTimeInterval(30), event: { event in
            if event["event"] as? String == "fixture-result" { received = true }
        }, note: { _ in })
        // The first worker ignores SIGTERM, so the next one's events wait for the kill a second after cancel.
        #expect(try await eventually { received })
        #expect(launches == 2)
    }

    @Test func launchFailureDoesNotLeaveAnAuthenticationOwnerBehind() {
        let worker = Authentication { child in
            child.executableURL = URL(fileURLWithPath: "/nonexistent-auto-kvpn-test-worker")
        }
        for _ in 0..<2 {
            do {
                try worker.start(settings: AccountSettings(username: "synthetic"), password: "fixture-secret",
                                 expiresAt: Date().addingTimeInterval(30), event: { _ in }, note: { _ in })
                Issue.record("The missing worker must not start.")
            } catch {
                #expect(!error.localizedDescription.contains("already running"))
            }
        }
    }

    /// The request line carries the Automatic SMS setting, with exactly the keys `auth_worker.py` accepts.
    @Test(arguments: [false, true]) func theWorkerRequestCarriesTheAutomaticSMSSetting(email: Bool) async throws {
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
        settings.automaticSMS = email
        settings.emailDelivery = email
        try worker.start(settings: settings, password: "fixture-secret", expiresAt: Date().addingTimeInterval(30),
                         event: { _ in }, note: { _ in })
        _ = try await eventually { !((try? Data(contentsOf: request))?.isEmpty ?? true) }
        let value = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: request)) as? [String: Any])
        #expect(Set(value.keys) == ["username", "password", "realm", "expires_at", "automatic_sms", "delivery"])
        #expect(value["delivery"] as? String == (email ? "email" : "sms"))
        #expect(value["automatic_sms"] as? Bool == false)
    }

    /// Runs a stand-in worker, a shell script given the request on standard input, to its end, and returns the
    /// events and notes the app received.
    @MainActor private func run(_ script: String) async throws -> (events: [String], notes: [String]) {
        let worker = Authentication { child in
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", "IFS= read -r line; " + script]
        }
        defer { worker.cancel() }
        var events: [String] = []
        var notes: [String] = []
        try worker.start(settings: AccountSettings(username: "synthetic"), password: "fixture-secret",
                         expiresAt: Date().addingTimeInterval(30),
                         event: { events.append($0["event"] as? String ?? "?") }, note: { notes.append($0) })
        try #require(try await eventually { events.last == "ended" })
        return (events, notes)
    }

    /// A worker that dies before its result, as on an interpreter too old for its syntax, leaves its exit status
    /// and the names in its traceback in the diagnostic messages, and none of the values in the traceback.
    @Test @MainActor func aWorkerThatEndsWithoutAResultLeavesItsExitAndTracebackNames() async throws {
        let traceback = """
            printf '%s\\n' 'Traceback (most recent call last):' \
              '  File "/Applications/AutoKVPN.app/Contents/Resources/auth_worker.py", line 12, in <module>' \
              '    from kvpn_gateway import sign_in  # fixture-secret' \
              '  File "/Users/someone/kvpn_gateway.py", line 57, in sign_in' \
              '    password: str | None = "fixture-secret"' \
              '           ^^^^^^^^^^' \
              "TypeError: unsupported operand type(s) for |: 'fixture-secret' and 'NoneType'" >&2
            exit 1
            """
        let (events, notes) = try await run(traceback)
        #expect(events == ["ended"])
        let note = try #require(notes.first)
        #expect(notes.count == 1)
        #expect(note.contains("The sign-in worker exited with status 1 without reporting a result."))
        #expect(note.contains("TypeError"))
        #expect(note.contains("auth_worker.py:12 in <module>, kvpn_gateway.py:57 in sign_in"))
        #expect(!note.contains("fixture-secret"))
        #expect(!note.contains("someone"))
        #expect(!note.contains("unsupported"))
        #expect(note.hasSuffix("Its error output: TypeError; innermost frames auth_worker.py:12 in <module>, kvpn_gateway.py:57 in sign_in; other lines not kept: 4."))
    }

    /// Lines that are not JSON objects are counted, never quoted, and a worker that is killed says by which
    /// signal.
    @Test @MainActor func unreadOutputAndASignalAreNotedWithoutTheirText() async throws {
        let (events, notes) = try await run("echo 'fixture-secret'; echo '[1]'; kill -9 $$")
        #expect(events == ["ended"])
        let note = try #require(notes.first)
        #expect(note.contains("The sign-in worker was stopped by signal 9 without reporting a result."))
        #expect(note.contains("Output lines that were not JSON objects, not read: 2."))
        #expect(!note.contains("fixture-secret"))
    }

    /// A worker that reports its result and exits cleanly adds nothing to the diagnostic messages.
    @Test @MainActor func aNormalEndAddsNoDiagnosticMessage() async throws {
        let (events, notes) = try await run("printf '%s\\n' '{\"event\":\"error\",\"kind\":\"network\"}'")
        #expect(events == ["error", "ended"])
        #expect(notes.isEmpty)
    }

    /// Only the last `errorTailLimit` bytes of error output are read, starting at a whole line.
    @Test func theErrorSummaryKeepsOnlyNamesFixedByTheSource() {
        let cut = Data(String(repeating: "x", count: WorkerEnd.errorTailLimit - 30).utf8)
            + Data("ValueError: fixture-secret\n  File \"/Users/someone/a.py\", line 3, in read\n    value = table[key]\nKeyError: 'fixture-secret'\n".utf8)
        #expect(WorkerEnd.errorSummary(cut) == "KeyError; innermost frames a.py:3 in read; other lines not kept: 1")
        // A line that only looks like an exception's name, such as a printed value, is not the end of a traceback
        // and is not kept, alone or after a finished traceback.
        let printed = Data("fixtureSecretError\nValueError: fixture-secret\n".utf8)
        #expect(WorkerEnd.errorSummary(printed) == "other lines not kept: 2")
        let after = Data("  File \"a.py\", line 3, in read\nKeyError: 'k'\nfixtureSecretError\n".utf8)
        #expect(WorkerEnd.errorSummary(after) == "KeyError; innermost frames a.py:3 in read; other lines not kept: 1")
        let warning = Data("/Users/someone/kvpn_sms.py:9: DeprecationWarning: fixture-secret\nfixture-secret\n".utf8)
        #expect(WorkerEnd.errorSummary(warning) == "warnings DeprecationWarning at kvpn_sms.py:9; other lines not kept: 1")
        #expect(WorkerEnd.errorSummary(Data()) == nil)
    }
}
