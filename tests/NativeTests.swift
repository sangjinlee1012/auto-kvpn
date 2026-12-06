// Native policy and network transaction checks. No VPN, route or DNS mutation occurs.
import Foundation
import Testing
@testable import KVPNCore

final class FakeNetwork: NetworkSystem {
    var commands: [[String]] = []
    var dns: [String] = []
    var dnsDomains: [String] = []
    var journal: [[String: String]] = []
    var failNetwork: String?
    var moved = false
    var failDeletion = false
    var failLookup = false
    var failJournalWrite = false
    var failDNSRemoval = false
    var lookupOverride: String?
    var routeReplies: [String: [String]] = [:]
    var installed = Set<String>()

    private var hostInstalled = false

    func run(_ path: String, _ arguments: [String]) throws -> (Int32, String) {
        commands.append([path] + arguments)
        if arguments.contains("get") {
            if failLookup { throw KVPNError.message("Synthetic route lookup timeout.") }
            if let lookupOverride { return (0, lookupOverride) }
            let target = arguments.last ?? ""
            if var replies = routeReplies[target], !replies.isEmpty {
                let reply = replies.removeFirst()
                routeReplies[target] = replies
                return (0, reply)
            }
            if target == "203.0.113.9", hostInstalled {
                return (0, "destination: 203.0.113.9\n gateway: 192.168.1.1\n interface: en0\n flags: <UP,GATEWAY,HOST>\n")
            }
            if installed.contains(target) {
                let parts = target.split(separator: "/")
                let length = Int(parts[1])!
                let mask = length == 0 ? UInt32(0) : UInt32.max << (32 - length)
                let text = [24, 16, 8, 0].map { String((mask >> $0) & 255) }.joined(separator: ".")
                return (0, "destination: \(parts[0])\n mask: \(text)\n interface: \(moved ? "en9" : "utun7")\n flags: <UP,STATIC>\n")
            }
            return (0, "destination: default\n mask: default\n gateway: 192.168.1.1\n interface: en0\n flags: <UP,GATEWAY>\n")
        }
        if arguments.contains("add") {
            if arguments.contains("-net") {
                let target = arguments[3]
                // Apple's route command can exit zero even when it reports an OS error.
                if target == failNetwork { return (0, "route: writing to routing socket: File exists\n") }
                installed.insert(target)
            } else { hostInstalled = true }
        }
        if arguments.contains("delete") {
            if arguments.contains("-net") {
                if failDeletion { return (0, "route: writing to routing socket: entry in use\n") }
                installed.remove(arguments[3])
            } else { hostInstalled = false }
        }
        return (0, "")
    }
    func setDNS(_ servers: [String], domains: [String]) throws { dns = servers; dnsDomains = domains }
    func removeDNS() throws {
        if failDNSRemoval { throw NetworkFailure.cleanupPending }
        dns = []
    }
    func loadRoutes() -> [[String: String]] { journal }
    func saveRoutes(_ routes: [[String: String]]) throws {
        if failJournalWrite { throw KVPNError.message("Synthetic journal write failure.") }
        journal = routes
    }
}

struct NativeTests {
    @Test(arguments: [
        "Failed to spawn script 'network-hook' for disconnect: Interrupted system call",
        "Script 'network-hook' returned error 1",
        "Script 'network-hook' exited abnormally (9)"
    ])
    func renewalContinuesAfterAnOldDisconnectScriptFails(diagnostic: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ready = folder.appendingPathComponent("ready")
        let system = FakeNetwork()
        var childPID: Int32 = 0
        let helper = Helper(network: NetworkConfiguration(system: system), stopGrace: 1, logOut: { _, complete in
            #expect(system.dns.isEmpty)
            #expect(system.installed.isEmpty)
            complete(LogoutResult(.succeeded, code: .http(302)))
        }) { child in
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", "trap 'printf \"%s\\n\" \"$2\" >&2; exit 1' HUP; : > \"$1\"; while :; do /bin/sleep 0.01; done",
                               "transport-test", ready.path, diagnostic]
            try child.run()
            childPID = child.processIdentifier
        }
        _ = helper.handle(["operation": "start", "cookie": "synthetic-cookie", "lifetime": 36000.0], peer: 501)
        defer { _ = helper.handle(["operation": "stop"], peer: 501) }
        let deadline = Date().addingTimeInterval(3)
        while !FileManager.default.fileExists(atPath: ready.path), Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        try #require(FileManager.default.fileExists(atPath: ready.path))
        let configured = helper.handle(["operation": "network", "values": ["reason": "connect", "VPNPID": String(childPID),
            "TUNDEV": "utun7", "INTERNAL_IP4_ADDRESS": "10.1.2.3", "VPNGATEWAY": "203.0.113.9",
            "INTERNAL_IP4_DNS": "143.248.1.177"]], peer: 0)
        try #require(configured["phase"] as? String == "connected")
        let fixture = ControllerFixture()
        fixture.now = Date()
        fixture.initial.desired = true
        fixture.helperBackend = { helper.handle($0, peer: 501) }
        fixture.controller.refresh()
        try #require(fixture.controller.connection == .connected)
        fixture.controller.renewSession(try #require(fixture.controller.renewalContext))
        repeat {
            Thread.sleep(forTimeInterval: 0.005)
            fixture.advance(2)
        } while fixture.authentication.starts == 0 && Date() < deadline
        let final = helper.handle(["operation": "status"], peer: 501)
        #expect(final["network_error"] as? String == "")
        #expect(final["logout"] as? String == "succeeded")
        #expect(fixture.authentication.starts == 1)
        #expect(fixture.controller.connection == .connecting)
        #expect(system.journal.isEmpty)
        #expect(TransportStop(helperStatus: final)?.hookFailure?.stage == .disconnect)
        if diagnostic.hasPrefix("Failed to spawn") {
            #expect(TransportStop(helperStatus: final)?.hookFailure?.status == EINTR)
        }
    }

    @Test func failedRouteObservationRetainsOwnershipUntilCleanupCanBeVerified() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        let owned = system.journal
        system.failLookup = true
        network.cleanup()
        #expect(network.cleanupIssue != nil)
        #expect(system.journal == owned)
        #expect(!system.installed.isEmpty)
        system.failLookup = false
        network.cleanup()
        #expect(network.cleanupIssue == nil)
        #expect(system.journal.isEmpty)
        #expect(system.installed.isEmpty)
    }

    @Test(arguments: [
        "Failed to spawn script 'network-hook' for connect: Interrupted system call",
        "Script 'network-hook' returned error 1",
        "Script 'network-hook' exited abnormally (9)"
    ])
    @MainActor func failedSetupRebuildsTransportWithTheSameSession(diagnostic: String) async throws {
        let system = FakeNetwork()
        var launches = 0
        var pid: Int32 = 0
        let helper = Helper(network: NetworkConfiguration(system: system), stopGrace: 0.1,
                            logOut: { _, complete in complete(LogoutResult(.succeeded)) }) { child in
            launches += 1
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = launches == 1
                ? ["-c", "printf '%s\\n' \"$1\" >&2; exec /bin/sleep 10", "setup-test", diagnostic]
                : ["-c", "exec /bin/sleep 10"]
            try child.run()
            pid = child.processIdentifier
        }
        _ = helper.handle(["operation": "start", "cookie": "synthetic-cookie", "lifetime": 36000.0], peer: 501)
        defer { _ = helper.handle(["operation": "stop"], peer: 501) }
        let deadline = Date().addingTimeInterval(3)
        var failed: [String: Any] = [:]
        repeat {
            try await Task.sleep(nanoseconds: 5_000_000)
            failed = helper.handle(["operation": "status"], peer: 501)
        } while failed["running"] as? Bool == true && Date() < deadline
        try #require(failed["network_failure"] as? String == "hookFailed")
        #expect(failed["session_available"] as? Bool == true)
        let fixture = ControllerFixture()
        fixture.now = Date()
        fixture.initial.desired = true
        fixture.helperBackend = { helper.handle($0, peer: 501) }
        fixture.scheduleRetry = { seconds, action in
            Controller.scheduleTimer(interval: 0.01, repeats: false) { _ in
                fixture.now.addTimeInterval(seconds)
                action()
            }
        }
        fixture.controller.refresh()
        #expect(fixture.controller.connection == .waiting)
        let resumedBy = Date().addingTimeInterval(1)
        while launches == 1, Date() < resumedBy { try await Task.sleep(nanoseconds: 5_000_000) }
        #expect(launches == 2)
        #expect(fixture.authentication.starts == 0)
        _ = helper.handle(["operation": "network", "values": ["reason": "connect", "VPNPID": String(pid),
            "TUNDEV": "utun7", "INTERNAL_IP4_ADDRESS": "10.1.2.3", "VPNGATEWAY": "203.0.113.9",
            "INTERNAL_IP4_DNS": "143.248.1.177"]], peer: 0)
        fixture.advance(2)
        #expect(fixture.controller.connection == .connected)
    }

    @Test func failedJournalCommitNeverConfirmsCleanup() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        system.failJournalWrite = true
        network.cleanup()
        #expect(network.cleanupIssue != nil)
        system.failJournalWrite = false
        network.cleanup()
        #expect(network.cleanupIssue == nil)
        #expect(system.journal.isEmpty)
    }

    @Test func malformedOwnershipIsPreservedWithoutDeletingOrInstallingRoutes() throws {
        let system = FakeNetwork()
        system.journal = [["target": "143.248.0.0/16", "kind": "net"]]
        let original = system.journal
        let network = NetworkConfiguration(system: system)
        #expect(network.cleanupIssue != nil)
        #expect(system.journal == original)
        #expect(throws: (any Error).self) { try network.apply(configuration()) }
        #expect(system.journal == original)
        #expect(system.installed.isEmpty)
    }

    @Test func aMoreSpecificRouteDoesNotEraseUnconfirmedOwnership() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        system.lookupOverride = "destination: 0.0.0.0\n mask: 255.0.0.0\n interface: utun7\n flags: <UP,STATIC>\n"
        network.cleanup()
        #expect(network.cleanupFailure == .routeObservationFailed)
        #expect(!system.journal.isEmpty)
        system.lookupOverride = nil
        network.cleanup()
        #expect(system.installed.isEmpty)
        #expect(system.journal.isEmpty)
    }

    @Test func dnsRemovalFailurePreventsAFalseCleanupConfirmation() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        system.failDNSRemoval = true
        network.cleanup()
        #expect(network.cleanupFailure == .cleanupPending)
        #expect(!system.dns.isEmpty)
        system.failDNSRemoval = false
        network.cleanup()
        #expect(network.cleanupIssue == nil)
        #expect(system.dns.isEmpty)
    }

    @Test func anObscuredRouteIsNeitherInstalledNorClaimed() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        system.routeReplies["0.0.0.0/1"] = ["destination: 0.0.0.0\n mask: 255.0.0.0\n interface: en9\n flags: <UP,STATIC>\n"]
        #expect(throws: NetworkFailure.routeObservationFailed) { try network.apply(configuration()) }
        #expect(!system.commands.contains { $0.contains("add") && $0.contains("0.0.0.0/1") })
        #expect(system.journal.isEmpty)
    }

    @Test func anObscuredPostDeletionObservationRetainsOwnership() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        system.routeReplies["0.0.0.0/1"] = [
            "destination: 0.0.0.0\n mask: 128.0.0.0\n interface: utun7\n flags: <UP,STATIC>\n",
            "destination: 0.0.0.0\n mask: 255.0.0.0\n interface: en9\n flags: <UP,STATIC>\n"
        ]
        network.cleanup()
        #expect(network.cleanupFailure == .routeObservationFailed)
        #expect(system.journal.contains { $0["target"] == "0.0.0.0/1" })
        network.cleanup()
        #expect(network.cleanupFailure == nil)
        #expect(system.journal.isEmpty)
        #expect(system.installed.isEmpty)
    }

    @Test func corruptJournalIsNotTreatedAsAnEmptyJournal() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("routes.json")
        let system = MacNetworkSystem(journal: file.path)
        #expect(try system.loadRoutes().isEmpty)
        let corrupt = Data("{broken".utf8)
        try corrupt.write(to: file)
        #expect(throws: NetworkFailure.ownershipUnreadable) { try system.loadRoutes() }
        #expect(try Data(contentsOf: file) == corrupt)
    }

    @Test func cleanupRetriesWithoutAUserRequestAndLogoutWaitsForSuccess() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        var pid: Int32 = 0
        var logouts = 0
        let helper = Helper(network: network, stopGrace: 0.1, logOut: { _, complete in
            #expect(system.installed.isEmpty)
            #expect(system.dns.isEmpty)
            logouts += 1
            complete(LogoutResult(.succeeded))
        }) { child in
            child.executableURL = URL(fileURLWithPath: "/bin/sleep")
            child.arguments = ["10"]
            try child.run()
            pid = child.processIdentifier
        }
        _ = helper.handle(["operation": "start", "cookie": "synthetic-cookie", "lifetime": 36000.0], peer: 501)
        defer {
            system.failDeletion = false
            _ = helper.handle(["operation": "stop"], peer: 501)
        }
        _ = helper.handle(["operation": "network", "values": ["reason": "connect", "VPNPID": String(pid),
            "TUNDEV": "utun7", "INTERNAL_IP4_ADDRESS": "10.1.2.3", "VPNGATEWAY": "203.0.113.9",
            "INTERNAL_IP4_DNS": "143.248.1.177"]], peer: 0)
        system.failDeletion = true
        _ = helper.handle(["operation": "stop"], peer: 501)
        var status: [String: Any] = [:]
        let stoppedBy = Date().addingTimeInterval(1)
        repeat {
            Thread.sleep(forTimeInterval: 0.005)
            status = helper.handle(["operation": "status"], peer: 501)
        } while status["cleanup_pending"] as? Bool != true && Date() < stoppedBy
        try #require(status["cleanup_pending"] as? Bool == true)
        #expect(logouts == 0)
        #expect(status["phase"] as? String == "stopping")
        system.failDeletion = false
        let cleanedBy = Date().addingTimeInterval(3)
        repeat {
            Thread.sleep(forTimeInterval: 0.01)
            status = helper.handle(["operation": "status"], peer: 501)
        } while status["phase"] as? String != "stopped" && Date() < cleanedBy
        #expect(status["phase"] as? String == "stopped")
        #expect(status["cleanup_pending"] as? Bool == false)
        #expect(logouts == 1)
        #expect(system.journal.isEmpty)
    }

    @Test func anUnresponsiveOwnedTransportIsKilledAfterTheGracePeriodAndRecordedAlongsideLogout() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ready = folder.appendingPathComponent("ready")
        let system = FakeNetwork()
        var childPID: Int32 = 0
        var launches = 0
        let helper = Helper(network: NetworkConfiguration(system: system), stopGrace: 0.05, logOut: { _, complete in
            complete(LogoutResult(.succeeded, code: .http(200)))
        }) { child in
            launches += 1
            // Ignore graceful signals and acknowledge readiness without contacting any network.
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", "trap '' TERM HUP; : > \"$1\"; while :; do /bin/sleep 0.1; done", "transport-test", ready.path]
            try child.run()
            childPID = child.processIdentifier
            let deadline = Date().addingTimeInterval(2)
            while !FileManager.default.fileExists(atPath: ready.path), Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        }
        let started = helper.handle(["operation": "start", "cookie": "synthetic-cookie", "lifetime": 36000.0], peer: 501)
        #expect(started["running"] as? Bool == true)
        let sessionStart = try #require(started["session_started_at"] as? Double)
        #expect(sessionStart > 0)
        let resumed = helper.handle(["operation": "resume"], peer: 501)
        #expect(resumed["session_started_at"] as? Double == sessionStart)
        #expect(FileManager.default.fileExists(atPath: ready.path))
        _ = helper.handle(["operation": "start", "cookie": "different-synthetic-cookie", "lifetime": 36000.0], peer: 501)
        #expect(launches == 1)
        _ = helper.handle(["operation": "stop"], peer: 501)
        let lateHook = helper.handle(["operation": "network", "values": ["reason": "connect", "VPNPID": String(childPID)]], peer: 0)
        #expect(lateHook["error"] == nil)
        #expect(lateHook["phase"] as? String == "stopping")
        #expect(system.commands.isEmpty)
        let deadline = Date().addingTimeInterval(2)
        var status: [String: Any] = [:]
        repeat {
            Thread.sleep(forTimeInterval: 0.005)
            // Repeated stop requests must not keep extending the grace period.
            _ = helper.handle(["operation": "stop"], peer: 501)
            status = helper.handle(["operation": "status"], peer: 501)
        } while status["running"] as? Bool == true && Date() < deadline
        #expect(status["running"] as? Bool == false)
        #expect(status["session_available"] as? Bool == false)
        #expect(status["session_started_at"] as? Double == 0)
        #expect(LogoutResult(helperStatus: status) == LogoutResult(.succeeded, code: .http(200)))
        let stop = try #require(TransportStop(helperStatus: status))
        #expect(stop.seconds >= 0.05)
        #expect(stop.graceSignalSent)
        #expect(stop.termination == .signal)
        #expect(stop.status == SIGKILL)
    }

    @Test func repeatedStopLogsOutTheOwnedSessionOnlyAfterTransportCleanup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ready = folder.appendingPathComponent("ready").path
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        #expect(!system.dns.isEmpty)
        #expect(!system.installed.isEmpty)
        let completionLock = NSLock()
        var finish: ((LogoutResult) -> Void)?
        var logoutRequests = 0
        let helper = Helper(network: network, stopGrace: 2, logOut: { cookie, complete in
            completionLock.lock()
            defer { completionLock.unlock() }
            #expect(cookie == "synthetic-cookie")
            #expect(system.dns.isEmpty)
            #expect(system.installed.isEmpty)
            logoutRequests += 1
            finish = complete
        }) { child in
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", "trap 'exit' HUP; : > \"$1\"; while :; do /bin/sleep 0.01; done", "transport-test", ready]
            try child.run()
        }
        _ = helper.handle(["operation": "start", "cookie": "synthetic-cookie", "lifetime": 36000.0], peer: 501)
        let deadline = Date().addingTimeInterval(2)
        while !FileManager.default.fileExists(atPath: ready) && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        try #require(FileManager.default.fileExists(atPath: ready))
        _ = helper.handle(["operation": "stop"], peer: 501)
        var status: [String: Any] = [:]
        repeat {
            Thread.sleep(forTimeInterval: 0.01)
            status = helper.handle(["operation": "stop"], peer: 501)
        } while status["running"] as? Bool == true && Date() < deadline
        #expect(status["phase"] as? String == "stopping")
        #expect(status["session_available"] as? Bool == false)
        let premature = helper.handle(["operation": "start", "cookie": "another-cookie", "lifetime": 36000.0], peer: 501)
        #expect(premature["running"] as? Bool == false)
        completionLock.lock()
        let complete = finish
        let requests = logoutRequests
        completionLock.unlock()
        #expect(requests == 1)
        try #require(complete)(LogoutResult(.succeeded, code: .http(302)))
        status = helper.handle(["operation": "status"], peer: 501)
        #expect(status["phase"] as? String == "stopped")
        #expect(status["logout"] as? String == "succeeded")
        #expect(LogoutResult(helperStatus: status) == LogoutResult(.succeeded, code: .http(302)))
    }

    func configuration(_ changes: [String: String] = [:]) throws -> TunnelConfiguration {
        var values = ["TUNDEV": "utun7", "INTERNAL_IP4_ADDRESS": "10.1.2.3", "VPNGATEWAY": "203.0.113.9",
                      "INTERNAL_IP4_DNS": "143.248.1.177 143.248.2.177"]
        values.merge(changes) { _, new in new }
        return try TunnelConfiguration(values)
    }

    @Test func testRetriesAreBoundedAndNetworkChangeResetsDelay() {
        var policy = RecoveryPolicy()
        let observed = (0..<10).map { _ in policy.delayAfterFailure() }
        #expect(observed == [2, 5, 10, 20, 30, 30, 30, 30, 30, 30])
        policy.networkChanged()
        #expect(policy.delayAfterFailure() == 2)
    }

    @Test func testRejectsMalformedNetworkInputBeforeEffects() {
        for changes in [["TUNDEV": "en0"], ["TUNDEV": "utun7; command"], ["INTERNAL_IP4_ADDRESS": "10.0.0.999"],
                        ["INTERNAL_IP4_DNS": "143.248.1.177\nremove"], ["CISCO_SPLIT_INC": "257"],
                        ["INTERNAL_IP6_ADDRESS": "::1"], ["CISCO_SPLIT_EXC": "1"]] {
            #expect(throws: (any Error).self) { try configuration(changes) }
        }
    }

    @Test func testDefaultTunnelKeepsPhysicalDefaultAndCleansOnlyItsRoutes() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        #expect(system.dns == ["143.248.1.177", "143.248.2.177"])
        #expect(system.installed == ["0.0.0.0/1", "128.0.0.0/1"])
        #expect(!system.commands.contains { $0.contains("default") })
        network.cleanup()
        #expect(system.installed == [])
        #expect(system.dns == [])
        #expect(system.journal == [])
    }

    @Test func splitTunnelSendsOnlyKAISTNamesToTheTunnelDNS() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration(["CISCO_SPLIT_INC": "1", "CISCO_SPLIT_INC_0_ADDR": "143.248.0.0",
                                         "CISCO_SPLIT_INC_0_MASKLEN": "16", "CISCO_DEF_DOMAIN": "Example.KAIST.ac.kr"]))
        #expect(system.installed == ["143.248.0.0/16"])
        #expect(system.dnsDomains == ["kaist.ac.kr", "248.143.in-addr.arpa", "example.kaist.ac.kr"])
        #expect(network.applied?.full == false)
    }

    @Test func fullTunnelSendsEveryNameToTheTunnelDNS() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        #expect(system.dnsDomains == [])
        #expect(throws: (any Error).self) { try configuration(["CISCO_SPLIT_DNS": "kaist.ac.kr,bad_name.kaist.ac.kr"]) }
    }

    @Test func testRouteConflictRollsBackEarlierAdditions() throws {
        let system = FakeNetwork()
        system.failNetwork = "128.0.0.0/1"
        let network = NetworkConfiguration(system: system)
        #expect(throws: (any Error).self) { try network.apply(configuration()) }
        #expect(system.installed == [])
        #expect(system.dns == [])
        #expect(!system.commands.contains { $0.contains("delete") && $0.contains("128.0.0.0/1") })
    }

    @Test func testLocationChangeDoesNotDeleteReplacementRoutes() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        system.moved = true
        system.commands = []
        network.cleanup()
        #expect(!system.commands.contains { $0.contains("delete") && $0.contains("-net") })
        #expect(system.dns == [])
    }

    @Test func failedCleanupRemainsRecordedAndCanBeRetried() throws {
        let system = FakeNetwork()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        system.failDeletion = true
        network.cleanup()
        #expect(network.cleanupIssue != nil)
        #expect(system.journal.count == 2)
        system.failDeletion = false
        network.cleanup()
        #expect(network.cleanupIssue == nil)
        #expect(system.journal.isEmpty)
        #expect(system.installed.isEmpty)
    }

    @Test func systemCommandTimeoutIsBounded() {
        let start = Date()
        #expect(throws: (any Error).self) { try execute("/bin/sleep", ["5"], timeout: 0.05) }
        #expect(Date().timeIntervalSince(start) < 2)
    }

    @Test func verboseSystemCommandIsDrainedWithABoundedDiagnosticPrefix() throws {
        let result = try execute("/usr/bin/head", ["-c", "131072", "/dev/zero"])
        #expect(result.0 == 0)
        #expect(result.1.utf8.count == 65_536)
    }

    @Test func testCookiesCannotInjectAdditionalInputLines() {
        #expect(validCookie("synthetic-cookie"))
        for value in ["short", "cookie\npassword", "cookie;command", String(repeating: "a", count: 2049)] {
            #expect(!validCookie(value))
        }
    }
}
