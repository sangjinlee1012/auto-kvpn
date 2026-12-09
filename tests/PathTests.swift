// Which link of the path is named and which DNS replies establish reachability. No probes run.
import Foundation
import Testing
@testable import KVPNCore

struct PathTests {
    /// Checks STA-9.
    @Test func routeComparisonUsesTheSameEndpointAndKeepsARestrictedPathUnavailable() {
        let pair = Probe.compareRoutes(server: "192.0.2.53", tunnel: "utun7", physical: "lo0", timeout: 3) { server, interface, timeout in
            #expect(server == "192.0.2.53")
            #expect(timeout == 3)
            if interface == "utun7" { return .success(25) }
            #expect(interface == "lo0")
            return .failure(.noAnswer(seconds: timeout))
        }
        #expect(pair.viaVPN == .success(25))
        #expect(pair.direct == .failure(.noAnswer(seconds: 3)))
        let invalid = Probe.compareRoutes(server: "192.0.2.53", tunnel: "en0", physical: "lo0", timeout: 3) { _, _, _ in
            Issue.record("An invalid route must not be measured")
            return .success(1)
        }
        #expect(invalid.viaVPN == .failure(.interfaceUnavailable("en0")) && invalid.direct == invalid.viaVPN)
    }

    /// Each way a probe fails is named in its own sentence, with the destination, the route and the budget.
    /// Checks PRG-3.
    @Test func everyProbeFailureNamesItsCause() {
        let cases: [(ProbeFailure, String)] = [
            (.noAnswer(seconds: 5), "No answer from 143.248.1.177 through the tunnel within 5 s."),
            (.noAnswer(seconds: 2.5), "No answer from 143.248.1.177 through the tunnel within 2.5 s."),
            (.rejected(errno: ECONNREFUSED), "The network rejected the request to 143.248.1.177 through the tunnel (Connection refused)."),
            (.refused(.send, errno: EHOSTUNREACH), "macOS could not send to ask 143.248.1.177 through the tunnel (No route to host)."),
            (.interfaceUnavailable("utun7"), "The interface utun7 is not available to ask 143.248.1.177."),
            (.noServer, "There was no DNS server to ask through the tunnel."),
            (.unusableAnswer, "143.248.1.177 replied through the tunnel, but not with an answer to the question."),
            (.resolverBusy, "macOS was still resolving earlier names, so 143.248.1.177 was not asked."),
        ]
        for (failure, sentence) in cases {
            #expect(failure.sentence(asking: "143.248.1.177", route: "through the tunnel") == sentence)
        }
        #expect(ProbeFailure.nameNotResolved(code: EAI_NONAME).sentence(asking: "kvpn.kaist.ac.kr", route: "over en0")
            .hasPrefix("kvpn.kaist.ac.kr did not resolve over en0 ("))
        let comparison = RouteComparison(time: time, destination: "143.248.1.177", viaVPN: .failure(.noAnswer(seconds: 5)),
                                         direct: .success(28))
        #expect(comparison.failures == ["No answer from 143.248.1.177 through the tunnel within 5 s."])
        let path = PathReport(network: wifi, internet: .unreachable(.noAnswer(seconds: 5)),
                              server: .unreachable(.rejected(errno: ECONNREFUSED)))
        #expect(path.failureReasons == [
            "Internet check: No answer from captive.apple.com over en0 within 5 s.",
            "KVPN server check: The network rejected the request to kvpn.kaist.ac.kr over en0 (Connection refused)."])
    }

    /// A resolver that is silent and a port that nobody listens on fail differently, against the real sockets of
    /// this Mac's loopback interface. Checks PRG-3.
    @Test func aDNSProbeTellsSilenceFromRejection() throws {
        let silent = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        try #require(silent >= 0)
        defer { close(silent) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(silent, $0, length) == 0 && getsockname(silent, $0, &length) == 0
            }
        }
        try #require(bound)
        let silentPort = UInt16(bigEndian: address.sin_port)
        #expect(Probe.dnsRoundTrip(server: "127.0.0.1", interface: "lo0", timeout: 0.3, port: silentPort)
            == .failure(.noAnswer(seconds: 0.3)))
        // Closing the socket frees its port, so the next request meets ICMP port unreachable.
        let closed = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        var closedAddress = address
        closedAddress.sin_port = 0
        _ = withUnsafeMutablePointer(to: &closedAddress) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(closed, $0, length) == 0 && getsockname(closed, $0, &length) == 0
            }
        }
        let closedPort = UInt16(bigEndian: closedAddress.sin_port)
        close(closed)
        #expect(Probe.dnsRoundTrip(server: "127.0.0.1", interface: "lo0", timeout: 0.3, port: closedPort)
            == .failure(.rejected(errno: ECONNREFUSED)))
        // A route that is not a tunnel is never asked, and each server says so.
        #expect(Probe.dnsCheck(servers: ["192.0.2.53", "192.0.2.54"], interface: "lo0", timeout: 1).failures == [
            "The interface lo0 is not available to ask 192.0.2.53.", "The interface lo0 is not available to ask 192.0.2.54."])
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
        // A thread of its own, which starts at once even while the suite's other tests fill every CPU.
        Thread.detachNewThread {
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
        #expect(Probe.dnsRoundTrip(server: "127.0.0.1", interface: "lo0", timeout: 3, port: port).milliseconds != nil)
    }

    let time = Date(timeIntervalSince1970: 10_000)
    let wifi = NetworkObservation(service: "Wi-Fi", interface: "en0", address: "192.0.2.10", dnsServers: ["192.0.2.1"])

    @Test func aWorkingPathHasNoProblem() {
        let report = PathReport(network: wifi, internet: .reachable(milliseconds: 9), server: .reachable(milliseconds: 8))
        #expect(report.problem == nil)
    }

    /// Checks REC-5.
    @Test(arguments: [InternetObservation.unreachable(.noAnswer(seconds: 5)), .dnsNotAnswering(.resolverBusy), .captivePortal, .noDNSServer])
    func aReachableGatewayIsNotBlockedByAnAuxiliaryCheck(internet: InternetObservation) {
        let report = PathReport(network: wifi, internet: internet, server: .reachable(milliseconds: 8))
        #expect(report.problem == nil)
    }

    @Test func anUnobservedGatewayIsNotReportedAsReadyForSignIn() {
        #expect(PathReport(network: wifi, internet: .reachable(milliseconds: 9)).problem == .serverUnconfirmed)
    }

    @Test func gatewayProbeStillRunsWhenTheAppleEndpointFails() {
        var checked = false
        let report = PathChecker.probe(network: wifi, internet: { _ in .unreachable(.noAnswer(seconds: 5)) }, server: { _ in
            checked = true
            return .reachable(milliseconds: 12)
        })
        #expect(checked)
        #expect(report.internet == .unreachable(.noAnswer(seconds: 5)))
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
                _ = release.wait(timeout: .now() + eventDeadline)
                return PathReport(network: nil)
            }
            return PathReport(network: wifi, internet: .reachable(milliseconds: 8), server: .reachable(milliseconds: 9))
        }
        checker.check { _ in }
        #expect(started.wait(timeout: .now() + eventDeadline) == .success)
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
        #expect(PathReport(network: wifi, internet: .unreachable(.noAnswer(seconds: 5))).problem?.mover == .app)
        let blocked = PathReport(network: wifi, internet: .reachable(milliseconds: 9), server: .unreachable(.rejected(errno: ECONNREFUSED)))
        #expect(blocked.problem == .serverUnreachable)
        #expect(blocked.problem?.link == .server)
        #expect(blocked.problem?.mover == .app)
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
        // The person chooses the port or the settings, and the path checks on the retry delays find the fix.
        #expect(moved?.mover == .appOrPerson(.networkSettings))
    }

    /// The phone hotspot as observed, IPv6 only with 464XLAT, a network with IPv6 and no translator, and the
    /// networks that keep their meaning: one with its own IPv4, and one with only self-assigned addresses.
    ///
    /// Checks REC-7.
    @Test func aNetworkWithoutItsOwnIPv4HasAnAddressAndIsProbedOverIPv6First() {
        let hotspot = NetworkObservation.usable(ipv4: ["192.0.0.2"], ipv6: ["fe80::1c2b:3a4d:5e6f:7a8b", "2001:db8:4a:1::5"])
        #expect(hotspot.ipv4 == .translated && hotspot.address == "2001:db8:4a:1::5")
        #expect(hotspot.ipv4.preferredFamily == .ipv6)
        let noTranslator = NetworkObservation.usable(ipv4: [], ipv6: ["2001:db8:4a:1::5"])
        #expect(noTranslator.ipv4 == .absent && noTranslator.address == "2001:db8:4a:1::5")
        #expect(noTranslator.ipv4.preferredFamily == .ipv6)
        let translatorOnly = NetworkObservation.usable(ipv4: ["192.0.0.2"], ipv6: [])
        #expect(translatorOnly.ipv4 == .translated && translatorOnly.address == "192.0.0.2")
        let dualStack = NetworkObservation.usable(ipv4: ["192.168.1.10"], ipv6: ["2001:db8::5"])
        #expect(dualStack.ipv4 == .native && dualStack.address == "192.168.1.10")
        #expect(dualStack.ipv4.preferredFamily == .ipv4)
        let selfAssigned = NetworkObservation.usable(ipv4: ["169.254.3.4"], ipv6: ["fe80::1"])
        #expect(selfAssigned.ipv4 == .selfAssigned && selfAssigned.address == nil)
        var phone = NetworkObservation(service: "iPhone", interface: "en0", address: noTranslator.address,
                                       dnsServers: ["fe80::1%en0"], ipv4: noTranslator.ipv4)
        #expect(PathReport(network: phone, internet: .reachable(milliseconds: 40), server: .reachable(milliseconds: 60)).problem == nil)
        phone.address = selfAssigned.address
        #expect(PathReport(network: phone).problem == .noAddress(service: "iPhone", savedOn: nil))
        // DHCP failed on a network with IPv6: the network works while the server answers, and the missing
        // address is named when it does not.
        let dhcpFailed = NetworkObservation.usable(ipv4: ["169.254.3.4"], ipv6: ["2001:db8::5"])
        #expect(dhcpFailed.ipv4 == .selfAssigned && dhcpFailed.address == "2001:db8::5")
        let wifi = NetworkObservation(service: "Wi-Fi", interface: "en0", address: dhcpFailed.address, dnsServers: ["192.0.2.1"],
                                      ipv4: dhcpFailed.ipv4)
        #expect(PathReport(network: wifi, internet: .reachable(milliseconds: 9), server: .reachable(milliseconds: 8)).problem == nil)
        #expect(PathReport(network: wifi, internet: .reachable(milliseconds: 9), server: .unreachable(.noAnswer(seconds: 5))).problem
            == .noAddress(service: "Wi-Fi", savedOn: nil))
    }

    /// The network observer tells two IPv6-only networks apart, whose translator addresses are the same, and does
    /// not see a move when only a temporary IPv6 address changes. A network with its own IPv4 is identified as
    /// before, by IPv4 alone.
    /// Checks REC-7.
    @Test func networkMovesAreSeenOnNetworksWithoutTheirOwnIPv4() {
        let clat: [String: Any] = ["PrimaryInterface": "en0", "Router": "192.0.0.1"]
        func signature(_ ipv4: [String: Any], _ v4: [String], router: String, _ v6: [String]) -> String {
            NetworkSignature.of(status: "satisfied", ipv4: ipv4, ipv4Addresses: v4, ipv6: ["PrimaryInterface": "en0", "Router": router],
                                ipv6Addresses: v6)
        }
        let hotspot = signature(clat, ["192.0.0.2"], router: "fe80::1", ["2001:db8:4a:1::5", "2001:db8:4a:1:a::9"])
        #expect(hotspot == signature(clat, ["192.0.0.2"], router: "fe80::1", ["2001:db8:4a:1::77", "2001:db8:4a:1:a::9"]))
        #expect(hotspot != signature(clat, ["192.0.0.2"], router: "fe80::1", ["2001:db8:77:2::5"]))
        #expect(hotspot != signature(clat, ["192.0.0.2"], router: "fe80::2", ["2001:db8:4a:1::5"]))
        let noTranslator = signature([:], [], router: "fe80::1", ["2001:db8:4a:1::5"])
        #expect(noTranslator != signature([:], [], router: "fe80::1", ["2001:db8:77:2::5"]))
        let wifi: [String: Any] = ["PrimaryInterface": "en0", "Router": "192.168.1.1"]
        #expect(signature(wifi, ["192.168.1.10"], router: "fe80::1", ["2001:db8:4a:1::5"])
            == signature(wifi, ["192.168.1.10"], router: "fe80::2", ["2001:db8:77:2::5"]))
        #expect(signature(wifi, ["192.168.1.10"], router: "fe80::1", []) != signature(wifi, ["192.168.1.11"], router: "fe80::1", []))
    }

    /// A probe address on this Mac's loopback interface.
    func loopback(_ text: String, port: UInt16) -> ProbeAddress {
        if text.contains(":") {
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = port.bigEndian
            inet_pton(AF_INET6, text, &address.sin6_addr)
            return withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ProbeAddress($0, length: socklen_t(MemoryLayout<sockaddr_in6>.size))! }
            }
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        inet_pton(AF_INET, text, &address.sin_addr)
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ProbeAddress($0, length: socklen_t(MemoryLayout<sockaddr_in>.size))! }
        }
    }

    /// A TCP listener on ::1 that answers each connection with `reply`, on a thread of its own, and its port.
    func ipv6Listener(reply: String) throws -> (Int32, UInt16) {
        let listener = Darwin.socket(AF_INET6, SOCK_STREAM, 0)
        try #require(listener >= 0)
        var address = sockaddr_in6()
        address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        address.sin6_family = sa_family_t(AF_INET6)
        address.sin6_addr = in6addr_loopback
        var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listener, $0, length) == 0 && getsockname(listener, $0, &length) == 0
            }
        }
        try #require(bound && listen(listener, 4) == 0)
        Thread.detachNewThread {
            while true {
                let connection = accept(listener, nil, nil)
                guard connection >= 0 else { return }
                var buffer = [UInt8](repeating: 0, count: 1024)
                _ = recv(connection, &buffer, buffer.count, 0)
                _ = send(connection, reply, reply.utf8.count, 0)
                close(connection)
            }
        }
        return (listener, UInt16(bigEndian: address.sin6_port))
    }

    /// On a network that offers IPv6 only, the probes reach a server over IPv6, also when IPv4 is tried first:
    /// an IPv4 attempt that is refused hands over at once, and one that never answers hands over after the
    /// Happy Eyeballs delay. Against real sockets on this Mac's loopback interface, where 127.0.0.2 never
    /// answers.
    /// Checks REC-7.
    @Test func aProbeReachesAServerOverIPv6WhenIPv4IsRefusedOrSilent() throws {
        let success = "HTTP/1.0 200 OK\r\nContent-Type: text/html\r\n\r\n<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>"
        let (listener, port) = try ipv6Listener(reply: success)
        defer { close(listener) }
        let refused = loopback("127.0.0.1", port: 0)
        let silent = loopback("127.0.0.2", port: 0)
        let ipv6 = loopback("::1", port: 0)
        #expect(Probe.connect([ipv6], preferring: .ipv6, port: port, interface: "lo0", timeout: 3).milliseconds != nil)
        #expect(Probe.connect([refused, ipv6], preferring: .ipv4, port: port, interface: "lo0", timeout: 3).milliseconds != nil)
        let began = ProcessInfo.processInfo.systemUptime
        #expect(Probe.captiveCheck([silent, ipv6], preferring: .ipv4, host: PathChecker.captiveHost, interface: "lo0", timeout: 3,
                                   port: port).isSuccess)
        #expect(ProcessInfo.processInfo.systemUptime - began >= Probe.attemptDelay)
        #expect(Probe.attempts([ipv6, refused, silent], preferring: .ipv4).map(\.family) == [.ipv4, .ipv6])
        #expect(Probe.attempts([refused], preferring: .ipv6).map(\.family) == [.ipv4])
    }

    /// A network where neither family answers fails, with the reason of the family the network offers.
    ///
    /// Checks REC-7.
    @Test func aProbeFailsWhenNoFamilyAnswersAndNamesTheOfferedFamily() throws {
        let (listener, port) = try ipv6Listener(reply: "")
        close(listener)
        let silent = loopback("127.0.0.2", port: 0)
        let closed = loopback("::1", port: 0)
        #expect(Probe.connect([closed, silent], preferring: .ipv4, port: port, interface: "lo0", timeout: 0.6)
            == .failure(.noAnswer(seconds: 0.6)))
        #expect(Probe.connect([closed, silent], preferring: .ipv6, port: port, interface: "lo0", timeout: 0.6)
            == .failure(.rejected(errno: ECONNREFUSED)))
    }
}

extension Probe.CaptiveResult {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
