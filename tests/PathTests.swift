// Which link of the path is named and which DNS replies establish reachability. No probes run.
import Foundation
import Testing
@testable import KVPNCore

struct PathTests {
    /// Checks STA-9.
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

    /// Checks REC-4.
    @Test func aLostDNSQueryIsSentAgainWithinTheBudget() throws {
        // A resolver on loopback whose first query is lost on the way. It answers the next one.
        let responder = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        try #require(responder >= 0)
        defer { close(responder) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(responder, $0, length) == 0 && getsockname(responder, $0, &length) == 0
            }
        }
        try #require(bound)
        var wait = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(responder, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        DispatchQueue.global().async {
            var buffer = [UInt8](repeating: 0, count: 512)
            var peer = sockaddr_storage()
            var peerLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
            for attempt in 0..<2 {
                let count = withUnsafeMutablePointer(to: &peer) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(responder, &buffer, buffer.count, 0, $0, &peerLength) }
                }
                guard count > 12 else { return }
                if attempt == 0 { continue }
                // The same question with one IPv4 answer, as in dnsHealthRequiresAnAnswerToTheActualQuestion.
                var reply = Array(buffer.prefix(count))
                reply[2] = 0x81
                reply[3] = 0x80
                reply[7] = 1
                reply += [0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 192, 0, 2, 1]
                _ = withUnsafePointer(to: &peer) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(responder, reply, reply.count, 0, $0, peerLength) }
                }
            }
        }
        let port = UInt16(bigEndian: address.sin_port)
        #expect(Probe.dnsRoundTrip(server: "127.0.0.1", interface: "lo0", timeout: 3, port: port) != nil)
    }

    let time = Date(timeIntervalSince1970: 10_000)
    let wifi = NetworkObservation(service: "Wi-Fi", interface: "en0", address: "192.0.2.10", dnsServers: ["192.0.2.1"])

    @Test func aWorkingPathHasNoProblem() {
        let report = PathReport(network: wifi, internet: .reachable(milliseconds: 9), server: .reachable(milliseconds: 8))
        #expect(report.problem == nil)
    }

    /// Checks REC-5.
    @Test(arguments: [InternetObservation.unreachable, .dnsNotAnswering, .captivePortal, .noDNSServer])
    func aReachableGatewayIsNotBlockedByAnAuxiliaryCheck(internet: InternetObservation) {
        let report = PathReport(network: wifi, internet: internet, server: .reachable(milliseconds: 8))
        #expect(report.problem == nil)
    }

    @Test func anUnobservedGatewayIsNotReportedAsReadyForSignIn() {
        #expect(PathReport(network: wifi, internet: .reachable(milliseconds: 9)).problem == .serverUnconfirmed)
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
        #expect(report.problem == nil)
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
        #expect(report.problem == nil)
        #expect(calls == 2)
    }

    /// Checks REC-5.
    @Test func theFirstBrokenLinkIsNamed() {
        #expect(PathReport(network: nil).problem == .noNetwork)
        #expect(PathReport(network: wifi, internet: .captivePortal).problem?.fix == .signInPage)
        #expect(PathReport(network: wifi, internet: .unreachable).problem?.needsPerson == false)
        let blocked = PathReport(network: wifi, internet: .reachable(milliseconds: 9), server: .unreachable)
        #expect(blocked.problem == .serverUnreachable)
        #expect(blocked.problem?.link == .server)
        #expect(blocked.problem?.needsPerson == false)
    }

    @Test func aDockOnAnotherPortIsExplainedByTheServiceThatHoldsTheSettings() {
        // The office Ethernet appears as a new service with no saved DNS when the dock moves to another Mac port.
        var dock = NetworkObservation(service: "Thunderbolt Ethernet Slot 0 2", interface: "en7", address: "192.0.2.20")
        dock.siblingWithSettings = "Thunderbolt Ethernet Slot 0"
        dock.siblingDNS = ["198.51.100.1", "198.51.100.2"]
        let problem = PathReport(network: dock, internet: .noDNSServer).problem
        #expect(problem?.link == .internet)
        #expect(problem?.fix == .networkSettings)
        #expect(problem?.sentence.contains("“Thunderbolt Ethernet Slot 0” has 198.51.100.1 and 198.51.100.2 saved") == true)
        dock.address = nil
        let moved = PathReport(network: dock).problem
        #expect(moved?.sentence.contains("Its saved settings are on") == true)
        // Only the person can choose the port, so this is not a wait.
        #expect(moved?.needsPerson == true)
    }

}
