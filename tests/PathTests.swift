// Which link of the path is named and which DNS replies establish reachability. No probes run.
import Foundation
import Testing
@testable import KVPNCore

struct PathTests {
    @Test func routeComparisonUsesTheSameEndpointAndKeepsARestrictedPathUnavailable() {
        let pair = Probe.compareRoutes(server: "192.0.2.53", tunnel: "utun7", physical: "lo0") { server, interface, timeout in
            #expect(server == "192.0.2.53")
            #expect(timeout == 3)
            if interface == "utun7" { return 25 }
            #expect(interface == "lo0")
            return nil
        }
        #expect(pair.viaVPN == 25)
        #expect(pair.direct == nil)
        let invalid = Probe.compareRoutes(server: "192.0.2.53", tunnel: "en0", physical: "lo0") { _, _, _ in
            Issue.record("An invalid route must not be measured")
            return 1
        }
        #expect(invalid.viaVPN == nil && invalid.direct == nil)
    }

    @Test func dnsHealthRequiresAnAnswerToTheActualQuestion() {
        // kaist.ac.kr A IN with one IPv4 answer, encoded independently of the probe.
        let query: [UInt8] = [0x12, 0x34, 0x01, 0, 0, 1, 0, 0, 0, 0, 0, 0,
                             5, 107, 97, 105, 115, 116, 2, 97, 99, 2, 107, 114, 0, 0, 1, 0, 1]
        let response: [UInt8] = [0x12, 0x34, 0x81, 0x80, 0, 1, 0, 1, 0, 0, 0, 0,
                                5, 107, 97, 105, 115, 116, 2, 97, 99, 2, 107, 114, 0, 0, 1, 0, 1,
                                0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 192, 0, 2, 1]
        #expect(Probe.isDNSAnswer(response, to: query))
        for (index, value): (Int, UInt8) in [(0, 0x99), (2, 0x83), (3, 0x82), (7, 0), (13, 120)] {
            var invalid = response
            invalid[index] = value
            #expect(!Probe.isDNSAnswer(invalid, to: query))
        }
        #expect(!Probe.isDNSAnswer(Array(response.prefix(12)), to: query))
    }

    let time = Date(timeIntervalSince1970: 10_000)
    let wifi = NetworkObservation(service: "Wi-Fi", interface: "en0", address: "192.0.2.10", dnsServers: ["192.0.2.1"])

    @Test func aWorkingPathHasNoFinding() {
        let report = PathReport(network: wifi, internet: .reachable(milliseconds: 9), server: .reachable(milliseconds: 8))
        #expect(report.finding == nil)
    }

    @Test(arguments: [InternetObservation.unreachable, .dnsNotAnswering, .captivePortal, .noDNSServer])
    func aReachableGatewayIsNotBlockedByAnAuxiliaryCheck(internet: InternetObservation) {
        let report = PathReport(network: wifi, internet: internet, server: .reachable(milliseconds: 8))
        #expect(report.finding == nil)
    }

    @Test func anUnobservedGatewayIsNotReportedAsReadyForSignIn() {
        #expect(PathReport(network: wifi, internet: .reachable(milliseconds: 9)).finding?.link == .server)
    }

    @Test func gatewayProbeStillRunsWhenTheAppleEndpointFails() {
        var checked = false
        let report = PathChecker.probe(network: wifi, internet: { _ in .unreachable }, server: { _ in
            checked = true
            return .reachable(milliseconds: 12)
        })
        #expect(checked)
        #expect(report.internet == .unreachable)
        #expect(report.server == .reachable(milliseconds: 12))
        #expect(report.finding == nil)
    }

    @Test @MainActor func aNewNetworkCheckDoesNotReuseAnInFlightResult() async {
        let release = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        var calls = 0
        let checker = PathChecker {
            calls += 1
            if calls == 1 {
                started.signal()
                _ = release.wait(timeout: .now() + 2)
                return PathReport(network: nil)
            }
            return PathReport(network: wifi, internet: .reachable(milliseconds: 8), server: .reachable(milliseconds: 9))
        }
        checker.check { _ in }
        #expect(started.wait(timeout: .now() + 1) == .success)
        checker.invalidate()
        let report = await withCheckedContinuation { continuation in
            checker.check { continuation.resume(returning: $0) }
            release.signal()
        }
        #expect(report.finding == nil)
        #expect(calls == 2)
    }

    @Test func theFirstBrokenLinkIsNamed() {
        #expect(PathReport(network: nil).finding?.link == .network)
        #expect(PathReport(network: wifi, internet: .captivePortal).finding?.fix == .signInPage)
        #expect(PathReport(network: wifi, internet: .unreachable).finding?.waiting == true)
        let blocked = PathReport(network: wifi, internet: .reachable(milliseconds: 9), server: .unreachable)
        #expect(blocked.finding?.link == .server)
        #expect(blocked.finding?.waiting == true)
    }

    @Test func aDockOnAnotherPortIsExplainedByTheServiceThatHoldsTheSettings() {
        // The office Ethernet appears as a new service with no saved DNS when the dock moves to another Mac port.
        var dock = NetworkObservation(service: "Thunderbolt Ethernet Slot 0 2", interface: "en7", address: "192.0.2.20")
        dock.siblingWithSettings = "Thunderbolt Ethernet Slot 0"
        dock.siblingDNS = ["198.51.100.1", "198.51.100.2"]
        let finding = PathReport(network: dock, internet: .noDNSServer).finding
        #expect(finding?.link == .internet)
        #expect(finding?.fix == .networkSettings)
        #expect(finding?.sentence.contains("“Thunderbolt Ethernet Slot 0” has 198.51.100.1 and 198.51.100.2 saved") == true)
        dock.address = nil
        #expect(PathReport(network: dock).finding?.sentence.contains("Its saved settings are on") == true)
    }

}
