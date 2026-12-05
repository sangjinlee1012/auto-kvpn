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
    var installed = Set<String>()

    func run(_ path: String, _ arguments: [String]) throws -> (Int32, String) {
        commands.append([path] + arguments)
        if arguments.contains("get") {
            if arguments.last == "203.0.113.9" {
                return (0, "destination: default\n gateway: 192.168.1.1\n interface: en0\n")
            }
            return (0, "interface: \(moved ? "en9" : "utun7")\n")
        }
        if arguments.contains("add"), arguments.contains("-net") {
            let target = arguments[3]
            if target == failNetwork { return (1, "exists") }
            installed.insert(target)
        }
        if arguments.contains("delete"), arguments.contains("-net") {
            if failDeletion { return (1, "busy") }
            installed.remove(arguments[3])
        }
        return (0, "")
    }
    func setDNS(_ servers: [String], domains: [String]) throws { dns = servers; dnsDomains = domains }
    func removeDNS() { dns = [] }
    func loadRoutes() -> [[String: String]] { journal }
    func saveRoutes(_ routes: [[String: String]]) throws { journal = routes }
}

struct NativeTests {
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

    @Test func testCookiesCannotInjectAdditionalInputLines() {
        #expect(validCookie("synthetic-cookie"))
        for value in ["short", "cookie\npassword", "cookie;command", String(repeating: "a", count: 2049)] {
            #expect(!validCookie(value))
        }
    }
}
