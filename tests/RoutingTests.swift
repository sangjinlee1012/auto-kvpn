// The VPN server's own route and the hook's reply time, against a simulated kernel. No real route changes.
import Foundation
import Testing
@testable import KVPNCore

/// KAIST's split tunnel as observed: 46 pushed routes, one of which (143.248.0.0/16) covers the VPN server.
/// The server sits inside that route on purpose. The tunnel address is a documentation address, the other routes
/// are from benchmark ranges, and 168.126.63.1 is a public resolver, none of them KAIST's.
func kaistSplitTunnel(server: String = RoutingTests.server, pid: Int32? = nil, reason: String = "connect") -> [String: String] {
    var values = ["reason": reason, "TUNDEV": "utun7", "INTERNAL_IP4_ADDRESS": "198.51.100.204", "VPNGATEWAY": server,
                  "INTERNAL_IP4_DNS": "143.248.1.177 168.126.63.1", "CISCO_SPLIT_INC": "46",
                  "CISCO_SPLIT_INC_0_ADDR": "143.248.0.0", "CISCO_SPLIT_INC_0_MASKLEN": "16"]
    for index in 1..<46 {
        let host = index % 3 == 0
        values["CISCO_SPLIT_INC_\(index)_ADDR"] = host ? "198.19.0.\(index)" : "198.18.\(index).0"
        values["CISCO_SPLIT_INC_\(index)_MASKLEN"] = host ? "32" : "24"
    }
    if let pid { values["VPNPID"] = String(pid) }
    return values
}

struct RoutingTests {
    static let server = "143.248.200.10"
    /// The server as OpenConnect reached it from the phone hotspot: its IPv4 address 143.248.117.165 behind the
    /// NAT64 well-known prefix 64:ff9b::/96 (RFC 6052).
    static let nat64Server = "64:ff9b::8ff8:75a5"
    /// An address outside KAIST's routes, from a documentation range.
    static let elsewhere = "203.0.113.5"

    /// A helper whose transport is a sleeping child, so hooks with its process id are accepted.
    func runningHelper(_ kernel: SimulatedKernel, log: TransportLog? = nil) throws -> (Helper, Int32) {
        var pid: Int32 = 0
        let helper = Helper(network: NetworkConfiguration(system: kernel), stopGrace: 0.1, log: log,
                            logOut: { _, complete in complete(LogoutResult(.succeeded)) }) { child in
            child.executableURL = URL(fileURLWithPath: "/bin/sleep")
            child.arguments = ["30"]
            try child.run()
            pid = child.processIdentifier
        }
        _ = helper.reply(.start(.synthetic("synthetic-cookie")))
        try #require(pid > 0)
        return (helper, pid)
    }

    /// One NET_RT_DUMP message, encoded independently of the parser: the header, then each socket address
    /// padded to four bytes. An empty socket address still takes four bytes.
    func dumpMessage(flags: Int32, interface: UInt16, addresses: [(Int32, [UInt8])]) -> [UInt8] {
        var body: [UInt8] = []
        var present: Int32 = 0
        for (slot, address) in addresses {
            present |= slot
            body += address + [UInt8](repeating: 0, count: address.count == 0 ? 4 : (4 - address.count % 4) % 4)
        }
        var header = rt_msghdr()
        header.rtm_msglen = UInt16(MemoryLayout<rt_msghdr>.size + body.count)
        header.rtm_version = UInt8(RTM_VERSION)
        header.rtm_type = UInt8(RTM_GET)
        header.rtm_index = interface
        header.rtm_flags = flags
        header.rtm_addrs = present
        return withUnsafeBytes(of: header) { Array($0) } + body
    }

    func inet(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> [UInt8] { [16, UInt8(AF_INET), 0, 0, a, b, c, d] + [UInt8](repeating: 0, count: 8) }

    @Test func theRoutingTableDumpIsDecodedWithClonesScopesAndShortMasks() throws {
        let link: [UInt8] = [20, UInt8(AF_LINK), 7, 0, 0, 0, 0, 0] + [UInt8](repeating: 0, count: 12)
        let bytes = dumpMessage(flags: RTF_UP | RTF_GATEWAY | RTF_STATIC, interface: 4,
                                addresses: [(RTA_DST, inet(0, 0, 0, 0)), (RTA_GATEWAY, inet(192, 168, 1, 1)), (RTA_NETMASK, [])])
            + dumpMessage(flags: RTF_UP | RTF_GATEWAY | RTF_HOST | RTF_WASCLONED | RTF_IFSCOPE, interface: 4,
                          addresses: [(RTA_DST, inet(143, 248, 200, 10)), (RTA_GATEWAY, inet(192, 168, 1, 1))])
            + dumpMessage(flags: RTF_UP | RTF_STATIC, interface: 7,
                          addresses: [(RTA_DST, inet(143, 248, 0, 0)), (RTA_GATEWAY, link), (RTA_NETMASK, [6, UInt8(AF_INET), 0, 0, 255, 255])])
            + dumpMessage(flags: RTF_STATIC, interface: 7, addresses: [(RTA_DST, inet(198, 18, 0, 0))])
        let names: [UInt16: String] = [4: "en0", 7: "utun7"]
        let table = try RoutingTable.parse(bytes) { names[$0] }
        #expect(table == [
            RouteEntry(network: IPv4Network(address: "0.0.0.0", length: 0), gateway: "192.168.1.1", interface: "en0", cloned: false, scoped: false),
            RouteEntry(network: IPv4Network(address: Self.server, length: 32), gateway: "192.168.1.1", interface: "en0", cloned: true, scoped: true),
            RouteEntry(network: IPv4Network(address: "143.248.0.0", length: 16), gateway: nil, interface: "utun7", cloned: false, scoped: false)
        ])
        #expect(RoutingTable.route(to: IPv4Network.number(Self.server)!, in: table)?.interface == "utun7")
        #expect(throws: NetworkFailure.routeObservationFailed) { try RoutingTable.parse(Array(bytes.dropLast(3))) { names[$0] } }
    }

    @Test func thisMacsRoutingTableCanBeReadWithoutPrivilege() throws {
        let table = try RoutingTable.read()
        #expect(table.contains { $0.interface.hasPrefix("lo") && $0.network.contains(IPv4Network.number("127.0.0.1")!) })
    }

    /// Checks NET-1.
    @Test func theServerRouteStaysOnThePhysicalNetworkWhenAPushedRouteCoversTheServer() throws {
        let kernel = SimulatedKernel()
        kernel.cloneDefaultRoute(for: Self.server)
        let network = NetworkConfiguration(system: kernel)
        try network.apply(TunnelConfiguration(kaistSplitTunnel()))
        #expect(kernel.tunnelRoutes.count == 46)
        #expect(kernel.path(to: Self.server) == SimulatedKernel.Path(interface: "en0", gateway: "192.168.1.1"))
        network.cleanup()
        #expect(network.cleanupFailure == nil)
        #expect(kernel.tunnelRoutes.isEmpty)
        #expect(kernel.hostRoutes(to: Self.server).isEmpty)
        #expect(kernel.journal.isEmpty)
    }

    /// Checks NET-1.
    @Test func attemptReconnectPointsTheServerRouteAtTheCurrentNetwork() throws {
        let kernel = SimulatedKernel()
        let (helper, pid) = try runningHelper(kernel)
        defer { _ = helper.reply(.stop) }
        let connected = helper.reply(.networkHook(kaistSplitTunnel(pid: pid)), peer: 0)
        try #require(connected.status?.transport.name == "connected")
        // Wi-Fi changes networks. The old server route leaves with en0, and the covering route takes over.
        kernel.join(interface: "en1", router: "10.0.0.1")
        try #require(kernel.path(to: Self.server)?.interface == "utun7")
        let reply = helper.reply(.networkHook(kaistSplitTunnel(pid: pid, reason: "attempt-reconnect")), peer: 0)
        #expect(reply.refusal == nil)
        #expect(kernel.path(to: Self.server) == SimulatedKernel.Path(interface: "en1", gateway: "10.0.0.1"))
        let reconnected = helper.reply(.networkHook(kaistSplitTunnel(pid: pid, reason: "reconnect")), peer: 0)
        #expect(reconnected.status?.transport.name == "connected")
        _ = helper.reply(.networkHook(kaistSplitTunnel(pid: pid, reason: "disconnect")), peer: 0)
        #expect(kernel.hostRoutes(to: Self.server).isEmpty)
        #expect(kernel.tunnelRoutes.isEmpty)
        #expect(kernel.journal.isEmpty)
    }

    /// The phone hotspot as observed: IPv6 only, with 464XLAT, and the server reached at a NAT64 address. The
    /// tunnel's routes are IPv4, so the server needs no route, and KAIST's networks go into the tunnel, not to the
    /// CLAT, while other IPv4 traffic keeps the CLAT.
    /// Checks NET-7.
    @Test func aSplitTunnelOnAnIPv6OnlyNetworkNeedsNoServerRoute() throws {
        let kernel = SimulatedKernel()
        kernel.joinIPv6Only()
        let (helper, pid) = try runningHelper(kernel)
        defer { _ = helper.reply(.stop) }
        let connected = helper.reply(.networkHook(kaistSplitTunnel(server: Self.nat64Server, pid: pid)), peer: 0)
        #expect(connected.status?.transport.name == "connected")
        #expect(kernel.tunnelRoutes.count == 46)
        #expect(!kernel.commands.contains { $0.contains("-host") })
        #expect(kernel.ipv6Commands.isEmpty)
        #expect(kernel.journal.count == 46 && kernel.journal.allSatisfy { $0["kind"] == "net" })
        #expect(kernel.dnsDomains == TunnelConfiguration.kaistDomains)
        #expect(kernel.path(to: "143.248.117.165")?.interface == "utun7")
        #expect(kernel.path(to: Self.elsewhere) == SimulatedKernel.Path(interface: "en0", gateway: SimulatedKernel.clatRouter))
        #expect(kernel.ipv6Path(to: Self.nat64Server) == "en0")
        _ = helper.reply(.networkHook(kaistSplitTunnel(server: Self.nat64Server, pid: pid, reason: "disconnect")), peer: 0)
        #expect(kernel.tunnelRoutes.isEmpty)
        #expect(kernel.journal.isEmpty)
        #expect(kernel.path(to: Self.elsewhere) == SimulatedKernel.Path(interface: "en0", gateway: SimulatedKernel.clatRouter))
    }

    /// A full tunnel takes all IPv4 traffic, the CLAT's too, with two half-default routes. The IPv4 default route
    /// to the CLAT stays, and the server stays on the network's IPv6 route.
    /// Checks NET-7.
    @Test func aFullTunnelOnAnIPv6OnlyNetworkKeepsTheServerOnIPv6() throws {
        let kernel = SimulatedKernel()
        kernel.joinIPv6Only()
        let (helper, pid) = try runningHelper(kernel)
        defer { _ = helper.reply(.stop) }
        var values = kaistSplitTunnel(server: Self.nat64Server, pid: pid)
        values["CISCO_SPLIT_INC"] = "0"
        let connected = helper.reply(.networkHook(values), peer: 0)
        #expect(connected.status?.transport.name == "connected")
        #expect(connected.status?.tunnel?.routes == .full)
        #expect(kernel.tunnelRoutes == ["0.0.0.0/1", "128.0.0.0/1"])
        #expect(kernel.path(to: Self.elsewhere)?.interface == "utun7")
        #expect(kernel.table.contains { $0.length == 0 && $0.gateway == SimulatedKernel.clatRouter })
        #expect(kernel.ipv6Path(to: Self.nat64Server) == "en0")
        #expect(kernel.ipv6Commands.isEmpty)
        #expect(kernel.dnsDomains.isEmpty)
    }

    /// Moves between an IPv4 Wi-Fi network and the hotspot while a session is held. OpenConnect reconnects to the
    /// address it first reached, so a transport started on the hotspot keeps its IPv6 server and needs no route
    /// anywhere, and a transport started on Wi-Fi keeps its IPv4 server, whose route then follows the CLAT's
    /// router.
    /// Checks NET-7.
    @Test func networkMovesKeepTheServerRouteRightInEitherFamily() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let logPath = folder.appendingPathComponent("transport.log").path
        let kernel = SimulatedKernel()
        kernel.joinIPv6Only()
        let (helper, pid) = try runningHelper(kernel, log: TransportLog(path: logPath))
        defer { _ = helper.reply(.stop) }
        func hook(_ reason: String, server: String) -> HelperAnswer {
            helper.reply(.networkHook(kaistSplitTunnel(server: server, pid: pid, reason: reason)), peer: 0)
        }
        try #require(hook("connect", server: Self.nat64Server).status?.transport.name == "connected")
        for (interface, router, ipv6) in [("en1", "192.168.1.1", false), ("en0", SimulatedKernel.clatRouter, true)] {
            kernel.join(interface: interface, router: router, link: ipv6 ? 32 : 24, ipv6: ipv6)
            #expect(hook("attempt-reconnect", server: Self.nat64Server).refusal == nil)
            #expect(!kernel.commands.contains { $0.contains("-host") })
            #expect(kernel.journal.allSatisfy { $0["kind"] == "net" })
            #expect(hook("reconnect", server: Self.nat64Server).status?.transport.name == "connected")
        }
        let log = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
        #expect(log.contains("The VPN server is reached over IPv6, outside the tunnel's IPv4 routes, so it has no server route."))
        #expect(log.components(separatedBy: "The VPN server is reached over IPv6 and needs no route.").count == 3)
        _ = hook("disconnect", server: Self.nat64Server)
        #expect(kernel.tunnelRoutes.isEmpty && kernel.journal.isEmpty)

        // A new transport on IPv4 Wi-Fi reaches the IPv4 server, then the Mac moves to the hotspot and back.
        kernel.join(interface: "en1", router: "192.168.1.1")
        try #require(hook("connect", server: Self.server).status?.transport.name == "connected")
        #expect(kernel.path(to: Self.server) == SimulatedKernel.Path(interface: "en1", gateway: "192.168.1.1"))
        kernel.joinIPv6Only()
        try #require(kernel.path(to: Self.server)?.interface == "utun7")
        #expect(hook("attempt-reconnect", server: Self.server).refusal == nil)
        #expect(kernel.path(to: Self.server) == SimulatedKernel.Path(interface: "en0", gateway: SimulatedKernel.clatRouter))
        kernel.join(interface: "en1", router: "192.168.1.1")
        #expect(hook("attempt-reconnect", server: Self.server).refusal == nil)
        #expect(kernel.path(to: Self.server) == SimulatedKernel.Path(interface: "en1", gateway: "192.168.1.1"))
        _ = hook("disconnect", server: Self.server)
        #expect(kernel.hostRoutes(to: Self.server).isEmpty && kernel.tunnelRoutes.isEmpty && kernel.journal.isEmpty)
        #expect(kernel.ipv6Commands.isEmpty)
    }

    /// Checks NET-5.
    @Test func aStatusRequestIsAnsweredWhileAHookConfiguresManyRoutes() async throws {
        let kernel = SimulatedKernel()
        let release = Signal()
        kernel.holdAfterFirstTunnelRoute = release
        let (helper, pid) = try runningHelper(kernel)
        defer { _ = helper.reply(.stop) }
        // Declared after the stop, so it runs first: a failed check must not leave the stop held.
        defer { release.raise() }
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("k" + UUID().uuidString.prefix(6))
        defer { try? FileManager.default.removeItem(at: folder) }
        let socket = folder.appendingPathComponent("s").path
        let server = LocalServer()
        // The real helper accepts hooks only from root. Here the test's own user stands in for root.
        try server.start(path: socket, owner: getuid()) { line, peer in
            let hook = line.map(HelperWire.decodeRequest).flatMap { try? $0.get() }.map {
                if case .networkHook = $0 { return true } else { return false }
            } ?? false
            return helper.serve(line, peer: hook ? 0 : peer)
        }
        let hookDone = Signal()
        var hookReply = HelperReply.unanswered
        Thread.detachNewThread {
            hookReply = (try? exchange(socket, HelperWire.encode(.networkHook(kaistSplitTunnel(pid: pid))), timeout: eventDeadline))
                .map(HelperWire.decodeReply) ?? .unanswered
            hookDone.raise()
        }
        // The hook is held after its first of 46 routes, so the status request arrives while it configures.
        try #require(try await eventually { !kernel.tunnelRoutes.isEmpty })
        let asked = Date()
        let status = HelperWire.decodeReply(try exchange(socket, HelperWire.encode(.status)))
        #expect(Date().timeIntervalSince(asked) < 1)
        #expect(status.status != nil)
        #expect(kernel.tunnelRoutes.count == 1)
        release.raise()
        try #require(try await eventually { hookDone.isRaised })
        #expect(hookReply.status?.transport.name == "connected")
        #expect(kernel.tunnelRoutes.count == 46)
    }
}
