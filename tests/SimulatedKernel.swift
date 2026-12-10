// A routing table that behaves like the macOS kernel where the helper depends on it. No real route changes.
import Foundation
@testable import KVPNCore

/// The macOS behaviour this reproduces, as observed on a connected Mac:
/// - After any connection the kernel keeps an interface-bound copy (WASCLONED, IFSCOPE) of the default
///   route for the VPN server. Adding a covering route, such as KAIST's 143.248.0.0/16, drops that copy.
/// - Ordinary traffic follows the longest installed prefix. When that is the default route, an
///   interface-bound copy on the default route's interface answers the lookup instead.
/// - route(8) can exit zero while it prints an error, and leaves the table unchanged.
/// - Leaving a network removes every route through that network's interface.
/// - On an IPv6-only network with 464XLAT, as a phone hotspot was observed, the interface holds the CLAT's address
///   192.0.0.2/32 and the IPv4 default route leads to 192.0.0.1, whose packets the CLAT translates to IPv6. The
///   IPv6 table is modelled only by its default route's interface, because the helper never changes it: any
///   route(8) command for IPv6 is recorded in `ipv6Commands` and changes nothing.
final class SimulatedKernel: NetworkSystem {
    struct Route: Equatable {
        var address: UInt32
        var length: Int
        var gateway: String?
        var interface: String
        var cloned = false
        var scoped = false

        var mask: UInt32 { length == 0 ? 0 : UInt32.max << (32 - length) }
        func contains(_ other: UInt32) -> Bool { other & mask == address & mask }
    }

    /// Where ordinary traffic to one address goes.
    struct Path: Equatable {
        let interface: String
        let gateway: String?
    }

    var table: [Route] = []
    var commands: [[String]] = []
    var dns: [String] = []
    var dnsDomains: [String] = []
    var journal: [[String: String]] = []
    /// Time each route(8) or ifconfig(8) command takes. A loaded Mac measured about 70 ms per launch.
    var commandDelay: TimeInterval = 0
    /// When set, every command after the first tunnel route is installed waits until this is raised, so a test
    /// can act while the helper is held midway through configuring, without depending on how fast the Mac is.
    var holdAfterFirstTunnelRoute: Signal?
    /// A network route whose installation reports an error and changes nothing.
    var failNetwork: String?
    var failDeletion = false
    var failTableRead = false
    var failJournalWrite = false
    var failDNSRemoval = false
    /// route(8) commands with -inet6, which the helper must never send.
    var ipv6Commands: [[String]] = []
    /// The interface of the IPv6 default route, nil on a network without IPv6.
    var ipv6Default: String?
    private let lock = NSLock()

    /// The IPv4 router a 464XLAT network's CLAT translates through, from the IPv4 Service Continuity Prefix
    /// 192.0.0.0/29 (RFC 7335). The interface's own address, 192.0.0.2, is not in the routing table.
    static let clatRouter = "192.0.0.1"

    init(interface: String = "en0", router: String = "192.168.1.1") { join(interface: interface, router: router) }

    /// Join a network: a default route through its router and a route onto its link, `link` bits long. `ipv6`
    /// says whether the network also has an IPv6 default route.
    func join(interface: String, router: String, link: Int = 24, ipv6: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        let physical = table.first { $0.length == 0 && !$0.scoped }?.interface
        table.removeAll { $0.interface == physical }
        let routerAddress = Self.number(router)
        let linkRoute = Route(address: 0, length: link, gateway: nil, interface: interface)
        table.append(Route(address: 0, length: 0, gateway: router, interface: interface))
        table.append(Route(address: routerAddress & linkRoute.mask, length: link, gateway: nil, interface: interface))
        ipv6Default = ipv6 ? interface : nil
    }

    /// Join an IPv6-only network with 464XLAT, as the phone hotspot was observed: 192.0.0.2/32 on the interface,
    /// the IPv4 default route through the CLAT's 192.0.0.1, and an IPv6 default route.
    func joinIPv6Only(interface: String = "en0") {
        join(interface: interface, router: Self.clatRouter, link: 32, ipv6: true)
    }

    /// The interface ordinary traffic to an IPv6 address leaves through. The helper installs no IPv6 route, so it
    /// is the IPv6 default route's interface.
    func ipv6Path(to address: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return ipv6Default
    }

    /// The interface-bound copy of the default route that macOS keeps for an address after a connection.
    func cloneDefaultRoute(for address: String) {
        lock.lock()
        defer { lock.unlock() }
        let route = table.first { $0.length == 0 && !$0.scoped }!
        table.append(Route(address: Self.number(address), length: 32, gateway: route.gateway, interface: route.interface,
                           cloned: true, scoped: true))
    }

    /// Another client now owns routes with the same destinations on another interface.
    func moveTunnelRoutes(to interface: String) {
        lock.lock()
        defer { lock.unlock() }
        for index in table.indices where table[index].interface.hasPrefix("utun") { table[index].interface = interface }
    }

    func path(to address: String) -> Path? {
        lock.lock()
        defer { lock.unlock() }
        return lookup(Self.number(address)).map { Path(interface: $0.interface, gateway: $0.gateway) }
    }

    /// Network routes on tunnel interfaces, as "address/length".
    var tunnelRoutes: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return Set(table.filter { $0.interface.hasPrefix("utun") && !$0.cloned }.map { "\(Self.text($0.address))/\($0.length)" })
    }

    /// Installed routes to exactly this host.
    func hostRoutes(to address: String) -> [Route] {
        lock.lock()
        defer { lock.unlock() }
        return table.filter { $0.length == 32 && $0.address == Self.number(address) && !$0.cloned }
    }

    func run(_ path: String, _ arguments: [String]) throws -> (Int32, String) {
        if commandDelay > 0 { Thread.sleep(forTimeInterval: commandDelay) }
        if let hold = holdAfterFirstTunnelRoute {
            // Polled every 5 ms: the test raises it within one status exchange.
            while !tunnelRoutes.isEmpty && !hold.isRaised { Thread.sleep(forTimeInterval: 0.005) }
        }
        lock.lock()
        defer { lock.unlock() }
        commands.append([path] + arguments)
        guard path == "/sbin/route" else { return (0, "") }
        if arguments.contains("-inet6") {
            ipv6Commands.append(arguments)
            return (0, "")
        }
        if arguments.contains("add") { return add(arguments) }
        if arguments.contains("delete") { return delete(arguments) }
        return (0, "")
    }

    func routes() throws -> [RouteEntry] {
        lock.lock()
        defer { lock.unlock() }
        if failTableRead { throw KVPNError.message("Synthetic routing table read failure.") }
        return table.map {
            RouteEntry(network: IPv4Network(address: $0.address, mask: $0.mask), gateway: $0.gateway, interface: $0.interface,
                       cloned: $0.cloned, scoped: $0.scoped)
        }
    }

    private func add(_ arguments: [String]) -> (Int32, String) {
        let route: Route
        if let index = arguments.firstIndex(of: "-host") {
            let gateway = arguments[index + 2]
            guard let next = lookup(Self.number(gateway)) else { return (0, "route: writing to routing socket: Network is unreachable\n") }
            route = Route(address: Self.number(arguments[index + 1]), length: 32, gateway: gateway, interface: next.interface)
        } else {
            let target = arguments[arguments.firstIndex(of: "-net")! + 1]
            if target == failNetwork { return (0, "route: writing to routing socket: File exists\n") }
            let parts = target.split(separator: "/")
            route = Route(address: Self.number(String(parts[0])), length: Int(parts[1])!, gateway: nil,
                          interface: arguments[arguments.firstIndex(of: "-interface")! + 1])
        }
        if table.contains(where: { !$0.scoped && $0.address == route.address && $0.length == route.length }) {
            return (0, "route: writing to routing socket: File exists\n")
        }
        table.removeAll { $0.cloned && route.contains($0.address) }
        table.append(route)
        return (0, "add \(route.length == 32 ? "host" : "net")\n")
    }

    private func delete(_ arguments: [String]) -> (Int32, String) {
        let host = arguments.firstIndex(of: "-host")
        let target = arguments[(host ?? arguments.firstIndex(of: "-net")!) + 1]
        if host == nil && failDeletion { return (0, "route: writing to routing socket: entry in use\n") }
        let parts = target.split(separator: "/")
        let address = Self.number(String(parts[0]))
        let length = parts.count == 2 ? Int(parts[1])! : 32
        let before = table.count
        table.removeAll { !$0.scoped && $0.address == address && $0.length == length }
        return before == table.count ? (0, "route: writing to routing socket: not in table\n") : (0, "delete\n")
    }

    private func lookup(_ address: UInt32) -> Route? {
        guard let best = table.filter({ !$0.scoped && !$0.cloned && $0.contains(address) }).max(by: { $0.length < $1.length }) else {
            return nil
        }
        if best.length == 0, let copy = table.first(where: { $0.cloned && $0.interface == best.interface && $0.address == address }) {
            return copy
        }
        return best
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

    static func number(_ text: String) -> UInt32 {
        text.split(separator: ".").reduce(UInt32(0)) { ($0 << 8) | UInt32($1)! }
    }

    static func text(_ number: UInt32) -> String {
        [24, 16, 8, 0].map { String((number >> $0) & 255) }.joined(separator: ".")
    }
}
