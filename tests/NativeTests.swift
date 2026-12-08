// Native policy and network transaction checks against a simulated kernel. No VPN, route or DNS mutation occurs.
import Foundation
import Testing
@testable import KVPNCore

struct NativeTests {
    /// Checks NET-6.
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
        let system = SimulatedKernel()
        var childPID: Int32 = 0
        let helper = Helper(network: NetworkConfiguration(system: system), stopGrace: 1, logOut: { _, complete in
            #expect(system.dns.isEmpty)
            #expect(system.tunnelRoutes.isEmpty)
            complete(LogoutResult(.succeeded, code: .http(302)))
        }) { child in
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", "trap 'printf \"%s\\n\" \"$2\" >&2; exit 1' HUP; : > \"$1\"; while :; do /bin/sleep 0.01; done",
                               "transport-test", ready.path, diagnostic]
            try child.run()
            childPID = child.processIdentifier
        }
        _ = helper.reply(.start(.synthetic("synthetic-cookie")))
        defer { _ = helper.reply(.stop) }
        let deadline = Date().addingTimeInterval(3)
        while !FileManager.default.fileExists(atPath: ready.path), Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        try #require(FileManager.default.fileExists(atPath: ready.path))
        let configured = helper.reply(.networkHook(["reason": "connect", "VPNPID": String(childPID),
            "TUNDEV": "utun7", "INTERNAL_IP4_ADDRESS": "10.1.2.3", "VPNGATEWAY": "203.0.113.9",
            "INTERNAL_IP4_DNS": "143.248.1.177"]), peer: 0)
        try #require(configured.status?.transport.name == "connected")
        let fixture = ControllerFixture()
        fixture.now = Date()
        fixture.initial.desired = true
        fixture.helperBackend = { helper.overTheWire($0) }
        fixture.controller.refresh()
        try #require(fixture.controller.display.connection == .connected)
        fixture.controller.renewSession(try #require(fixture.controller.display.renewableSession))
        repeat {
            Thread.sleep(forTimeInterval: 0.005)
            fixture.advance(2)
        } while fixture.authentication.starts == 0 && Date() < deadline
        let final = try #require(helper.reply(.status).status)
        #expect(final.network == .clean)
        #expect(final.lastStop?.logout?.outcome == .succeeded)
        #expect(fixture.authentication.starts == 1)
        // The requested renewal signs in, shown as the planned interruption it is (RNW-2).
        #expect(fixture.controller.display.connection == .renewing)
        #expect(system.journal.isEmpty)
        #expect(final.lastStop?.transport?.hookFailure?.stage == .disconnect)
        if diagnostic.hasPrefix("Failed to spawn") {
            #expect(final.lastStop?.transport?.hookFailure?.status == EINTR)
        }
    }

    @Test func failedRouteObservationRetainsOwnershipUntilCleanupCanBeVerified() throws {
        let system = SimulatedKernel()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        let owned = system.journal
        system.failTableRead = true
        network.cleanup()
        #expect(network.cleanupFailure != nil)
        #expect(system.journal == owned)
        #expect(!system.tunnelRoutes.isEmpty)
        system.failTableRead = false
        network.cleanup()
        #expect(network.cleanupFailure == nil)
        #expect(system.journal.isEmpty)
        #expect(system.tunnelRoutes.isEmpty)
    }

    /// Checks NET-6.
    @Test(arguments: [
        "Failed to spawn script 'network-hook' for connect: Interrupted system call",
        "Script 'network-hook' returned error 1",
        "Script 'network-hook' exited abnormally (9)"
    ])
    @MainActor func failedSetupRebuildsTransportWithTheSameSession(diagnostic: String) async throws {
        let system = SimulatedKernel()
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
        _ = helper.reply(.start(.synthetic("synthetic-cookie")))
        defer { _ = helper.reply(.stop) }
        let deadline = Date().addingTimeInterval(3)
        var failed: HelperStatus?
        repeat {
            try await Task.sleep(nanoseconds: 5_000_000)
            failed = helper.reply(.status).status
        } while failed?.transport.id != nil && Date() < deadline
        try #require(failed?.network.failure == .hookFailed)
        #expect(failed?.session.isHeld == true)
        let fixture = ControllerFixture()
        fixture.now = Date()
        fixture.initial.desired = true
        fixture.helperBackend = { helper.overTheWire($0) }
        fixture.controller.refresh()
        #expect(fixture.controller.display.connection == .waiting)
        // Wait out each retry the controller schedules, on the fixture's clock.
        let resumedBy = Date().addingTimeInterval(1)
        while launches == 1, Date() < resumedBy {
            if let due = fixture.controller.machine.nextDeadline { fixture.now = max(fixture.now, due) }
            fixture.controller.timerFired()
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(launches == 2)
        #expect(fixture.authentication.starts == 0)
        _ = helper.reply(.networkHook(["reason": "connect", "VPNPID": String(pid),
            "TUNDEV": "utun7", "INTERNAL_IP4_ADDRESS": "10.1.2.3", "VPNGATEWAY": "203.0.113.9",
            "INTERNAL_IP4_DNS": "143.248.1.177"]), peer: 0)
        fixture.advance(2)
        #expect(fixture.controller.display.connection == .connected)
    }

    /// Checks NET-3.
    @Test func failedJournalCommitNeverConfirmsCleanup() throws {
        let system = SimulatedKernel()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        system.failJournalWrite = true
        network.cleanup()
        #expect(network.cleanupFailure != nil)
        system.failJournalWrite = false
        network.cleanup()
        #expect(network.cleanupFailure == nil)
        #expect(system.journal.isEmpty)
    }

    @Test func malformedOwnershipIsPreservedWithoutDeletingOrInstallingRoutes() throws {
        let system = SimulatedKernel()
        system.journal = [["target": "143.248.0.0/16", "kind": "net"]]
        let original = system.journal
        let network = NetworkConfiguration(system: system)
        #expect(network.cleanupFailure != nil)
        #expect(system.journal == original)
        #expect(throws: (any Error).self) { try network.apply(configuration()) }
        #expect(system.journal == original)
        #expect(system.tunnelRoutes.isEmpty)
    }

    /// Checks NET-3.
    @Test func anotherClientsMoreSpecificRouteIsKeptWhileOwnedRoutesAreRemoved() throws {
        let system = SimulatedKernel()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        _ = try system.run("/sbin/route", ["-n", "add", "-net", "0.0.0.0/8", "-interface", "utun9"])
        network.cleanup()
        #expect(network.cleanupFailure == nil)
        #expect(system.tunnelRoutes == ["0.0.0.0/8"])
        #expect(system.journal.isEmpty)
    }

    /// Checks NET-4.
    @Test func anExistingRouteToAPushedNetworkIsAConflictAndNothingIsInstalled() throws {
        let system = SimulatedKernel()
        _ = try system.run("/sbin/route", ["-n", "add", "-net", "128.0.0.0/1", "-interface", "utun9"])
        let network = NetworkConfiguration(system: system)
        #expect(throws: NetworkFailure.routeConflict) { try network.apply(configuration()) }
        #expect(system.tunnelRoutes == ["128.0.0.0/1"])
        #expect(system.hostRoutes(to: "203.0.113.9").isEmpty)
        #expect(system.journal.isEmpty)
    }

    @Test func dnsRemovalFailurePreventsAFalseCleanupConfirmation() throws {
        let system = SimulatedKernel()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        system.failDNSRemoval = true
        network.cleanup()
        #expect(network.cleanupFailure == .cleanupPending)
        #expect(!system.dns.isEmpty)
        system.failDNSRemoval = false
        network.cleanup()
        #expect(network.cleanupFailure == nil)
        #expect(system.dns.isEmpty)
    }

    /// Checks NET-3.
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

    /// Checks NET-3.
    @Test func cleanupRetriesWithoutAUserRequestAndLogoutWaitsForSuccess() throws {
        let system = SimulatedKernel()
        let network = NetworkConfiguration(system: system)
        var pid: Int32 = 0
        var logouts = 0
        let helper = Helper(network: network, stopGrace: 0.1, logOut: { _, complete in
            #expect(system.tunnelRoutes.isEmpty)
            #expect(system.dns.isEmpty)
            logouts += 1
            complete(LogoutResult(.succeeded))
        }) { child in
            child.executableURL = URL(fileURLWithPath: "/bin/sleep")
            child.arguments = ["10"]
            try child.run()
            pid = child.processIdentifier
        }
        _ = helper.reply(.start(.synthetic("synthetic-cookie")))
        defer {
            system.failDeletion = false
            _ = helper.reply(.stop)
        }
        _ = helper.reply(.networkHook(["reason": "connect", "VPNPID": String(pid),
            "TUNDEV": "utun7", "INTERNAL_IP4_ADDRESS": "10.1.2.3", "VPNGATEWAY": "203.0.113.9",
            "INTERNAL_IP4_DNS": "143.248.1.177"]), peer: 0)
        system.failDeletion = true
        _ = helper.reply(.stop)
        var status: HelperStatus?
        let stoppedBy = Date().addingTimeInterval(1)
        repeat {
            Thread.sleep(forTimeInterval: 0.005)
            status = helper.reply(.status).status
        } while !(status?.network.isCleanupPending ?? false) && Date() < stoppedBy
        try #require(status?.network.isCleanupPending == true)
        #expect(logouts == 0)
        // The transport has ended. Its logout waits for the routes to be removed.
        #expect(status?.transport == .loggingOut)
        system.failDeletion = false
        let cleanedBy = Date().addingTimeInterval(3)
        repeat {
            Thread.sleep(forTimeInterval: 0.01)
            status = helper.reply(.status).status
        } while status?.transport != .stopped && Date() < cleanedBy
        #expect(status?.transport == .stopped)
        #expect(status?.network.isCleanupPending == false)
        #expect(logouts == 1)
        #expect(system.journal.isEmpty)
    }

    @Test func anUnresponsiveOwnedTransportIsKilledAfterTheGracePeriodAndRecordedAlongsideLogout() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ready = folder.appendingPathComponent("ready")
        let system = SimulatedKernel()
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
        let started = try #require(helper.reply(.start(.synthetic("synthetic-cookie"))).status)
        #expect(started.transport.id != nil)
        let sessionStart = try #require(started.session.times?.startedAt)
        let resumed = helper.reply(.resume).status
        #expect(resumed?.session.times?.startedAt == sessionStart)
        #expect(FileManager.default.fileExists(atPath: ready.path))
        _ = helper.reply(.start(.synthetic("different-synthetic-cookie")))
        #expect(launches == 1)
        _ = helper.reply(.stop)
        let lateHook = helper.reply(.networkHook(["reason": "connect", "VPNPID": String(childPID)]), peer: 0)
        #expect(lateHook.status?.transport.name == "stopping")
        #expect(system.commands.isEmpty)
        let deadline = Date().addingTimeInterval(2)
        var status: HelperStatus?
        repeat {
            Thread.sleep(forTimeInterval: 0.005)
            // Repeated stop requests must not keep extending the grace period.
            _ = helper.reply(.stop)
            status = helper.reply(.status).status
        } while status?.transport.id != nil && Date() < deadline
        #expect(status?.transport.id == nil)
        #expect(status?.session == SessionStatus.none)
        #expect(status?.lastStop?.logout == LogoutResult(.succeeded, code: .http(200)))
        let stop = try #require(status?.lastStop?.transport)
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
        let system = SimulatedKernel()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        #expect(!system.dns.isEmpty)
        #expect(!system.tunnelRoutes.isEmpty)
        let completionLock = NSLock()
        var finish: ((LogoutResult) -> Void)?
        var logoutRequests = 0
        let helper = Helper(network: network, stopGrace: 2, logOut: { cookie, complete in
            completionLock.lock()
            defer { completionLock.unlock() }
            #expect(cookie == "synthetic-cookie")
            #expect(system.dns.isEmpty)
            #expect(system.tunnelRoutes.isEmpty)
            logoutRequests += 1
            finish = complete
        }) { child in
            child.executableURL = URL(fileURLWithPath: "/bin/sh")
            child.arguments = ["-c", "trap 'exit' HUP; : > \"$1\"; while :; do /bin/sleep 0.01; done", "transport-test", ready]
            try child.run()
        }
        _ = helper.reply(.start(.synthetic("synthetic-cookie")))
        let deadline = Date().addingTimeInterval(2)
        while !FileManager.default.fileExists(atPath: ready) && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        try #require(FileManager.default.fileExists(atPath: ready))
        _ = helper.reply(.stop)
        var status: HelperStatus?
        repeat {
            Thread.sleep(forTimeInterval: 0.01)
            status = helper.reply(.stop).status
        } while status?.transport.id != nil && Date() < deadline
        // The transport has ended and its logout runs.
        #expect(status?.transport == .loggingOut)
        #expect(status?.session == SessionStatus.none)
        let premature = helper.reply(.start(.synthetic("another-cookie"))).status
        #expect(premature?.transport.id == nil)
        completionLock.lock()
        let complete = finish
        let requests = logoutRequests
        completionLock.unlock()
        #expect(requests == 1)
        let completeLogout = try #require(complete)
        completeLogout(LogoutResult(.succeeded, code: .http(302)))
        status = helper.reply(.status).status
        #expect(status?.transport == .stopped)
        #expect(status?.lastStop?.logout == LogoutResult(.succeeded, code: .http(302)))
    }

    func configuration(_ changes: [String: String] = [:]) throws -> TunnelConfiguration {
        var values = ["TUNDEV": "utun7", "INTERNAL_IP4_ADDRESS": "10.1.2.3", "VPNGATEWAY": "203.0.113.9",
                      "INTERNAL_IP4_DNS": "143.248.1.177 143.248.2.177"]
        values.merge(changes) { _, new in new }
        return try TunnelConfiguration(values)
    }

    /// Checks REC-3.
    @Test func testRetriesAreBoundedAndNetworkChangeResetsDelay() {
        var policy = RecoveryPolicy()
        let observed = (0..<10).map { _ in policy.delayAfterFailure() }
        #expect(observed == [2, 5, 10, 20, 30, 30, 30, 30, 30, 30])
        policy.networkChanged()
        #expect(policy.delayAfterFailure() == 2)
    }

    /// Checks NET-4.
    @Test func testRejectsMalformedNetworkInputBeforeEffects() {
        for changes in [["TUNDEV": "en0"], ["TUNDEV": "utun7; command"], ["INTERNAL_IP4_ADDRESS": "10.0.0.999"],
                        ["INTERNAL_IP4_DNS": "143.248.1.177\nremove"], ["CISCO_SPLIT_INC": "257"],
                        ["INTERNAL_IP6_ADDRESS": "::1"], ["CISCO_SPLIT_EXC": "1"]] {
            #expect(throws: (any Error).self) { try configuration(changes) }
        }
    }

    /// Checks PRG-4.
    @Test func testDefaultTunnelKeepsPhysicalDefaultAndCleansOnlyItsRoutes() throws {
        let system = SimulatedKernel()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        #expect(system.dns == ["143.248.1.177", "143.248.2.177"])
        #expect(system.tunnelRoutes == ["0.0.0.0/1", "128.0.0.0/1"])
        #expect(!system.commands.contains { $0.contains("default") })
        network.cleanup()
        #expect(system.tunnelRoutes == [])
        #expect(system.dns == [])
        #expect(system.journal == [])
    }

    /// Checks NET-2.
    @Test func splitTunnelSendsOnlyKAISTNamesToTheTunnelDNS() throws {
        let system = SimulatedKernel()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration(["CISCO_SPLIT_INC": "1", "CISCO_SPLIT_INC_0_ADDR": "143.248.0.0",
                                         "CISCO_SPLIT_INC_0_MASKLEN": "16", "CISCO_DEF_DOMAIN": "Example.KAIST.ac.kr"]))
        #expect(system.tunnelRoutes == ["143.248.0.0/16"])
        #expect(system.dnsDomains == ["kaist.ac.kr", "248.143.in-addr.arpa", "example.kaist.ac.kr"])
        #expect(network.applied?.full == false)
    }

    /// Checks NET-2.
    @Test func fullTunnelSendsEveryNameToTheTunnelDNS() throws {
        let system = SimulatedKernel()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        #expect(system.dnsDomains == [])
        #expect(throws: (any Error).self) { try configuration(["CISCO_SPLIT_DNS": "kaist.ac.kr,bad_name.kaist.ac.kr"]) }
    }

    /// Checks NET-4.
    @Test func aRouteThatFailsToInstallRollsBackEarlierAdditions() throws {
        let system = SimulatedKernel()
        system.failNetwork = "128.0.0.0/1"
        let network = NetworkConfiguration(system: system)
        #expect(throws: (any Error).self) { try network.apply(configuration()) }
        #expect(system.tunnelRoutes == [])
        #expect(system.dns == [])
        #expect(!system.commands.contains { $0.contains("delete") && $0.contains("128.0.0.0/1") })
    }

    /// Checks PRG-4.
    @Test func testLocationChangeDoesNotDeleteReplacementRoutes() throws {
        let system = SimulatedKernel()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        system.moveTunnelRoutes(to: "en9")
        system.commands = []
        network.cleanup()
        #expect(!system.commands.contains { $0.contains("delete") && $0.contains("-net") })
        #expect(system.dns == [])
    }

    @Test func failedCleanupRemainsRecordedAndCanBeRetried() throws {
        let system = SimulatedKernel()
        let network = NetworkConfiguration(system: system)
        try network.apply(configuration())
        system.failDeletion = true
        network.cleanup()
        #expect(network.cleanupFailure != nil)
        #expect(system.journal.count == 2)
        system.failDeletion = false
        network.cleanup()
        #expect(network.cleanupFailure == nil)
        #expect(system.journal.isEmpty)
        #expect(system.tunnelRoutes.isEmpty)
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

    /// Checks PRG-5.
    @Test func testCookiesCannotInjectAdditionalInputLines() {
        #expect(validCookie("synthetic-cookie"))
        for value in ["short", "cookie\npassword", "cookie;command", String(repeating: "a", count: 2049)] {
            #expect(!validCookie(value))
        }
    }
}
