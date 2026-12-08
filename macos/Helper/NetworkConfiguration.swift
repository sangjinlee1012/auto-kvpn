// Install only connection-owned routes and temporary DNS. Saved service settings are untouched.
import Foundation

/// The tunnel OpenConnect's network hook describes, validated: its interface, addresses, DNS and routes.
struct TunnelConfiguration {
    let device: String
    let address: String
    let gateway: String
    let dns: [String]
    let networks: [String]
    /// True when KAIST sends no route list or a default route: then all IPv4 traffic uses the tunnel.
    let full: Bool
    /// Names the tunnel's DNS servers answer in a split tunnel. Other names keep using the network's own DNS,
    /// which is faster and gives nearby content servers. A full tunnel sends every name to the tunnel's DNS.
    let domains: [String]
    let mtu: Int

    /// KAIST's own names and the reverse names of its 143.248.0.0/16 addresses.
    static let kaistDomains = ["kaist.ac.kr", "248.143.in-addr.arpa"]

    init(_ values: [String: String]) throws {
        device = values["TUNDEV"] ?? ""
        address = values["INTERNAL_IP4_ADDRESS"] ?? ""
        gateway = values["VPNGATEWAY"] ?? ""
        dns = (values["INTERNAL_IP4_DNS"] ?? "").split(separator: " ").map(String.init)
        mtu = Int(values["INTERNAL_IP4_MTU"] ?? "1400") ?? 0
        guard validTunnel(device), validIPv4(address), validIPv4(gateway),
              !dns.isEmpty, dns.count <= 8, dns.allSatisfy(validIPv4), (576...9000).contains(mtu),
              (values["INTERNAL_IP6_ADDRESS"] ?? "").isEmpty,
              Int(values["CISCO_SPLIT_EXC"] ?? "0") == 0 else {
            throw NetworkFailure.unsupportedConfiguration
        }
        guard let count = Int(values["CISCO_SPLIT_INC"] ?? "0"), (0...256).contains(count) else {
            throw NetworkFailure.unsupportedConfiguration
        }
        var routes: [String] = []
        for index in 0..<count {
            let prefix = "CISCO_SPLIT_INC_\(index)_"
            guard let network = values[prefix + "ADDR"], validIPv4(network),
                  let length = Int(values[prefix + "MASKLEN"] ?? ""), (0...32).contains(length) else {
                throw NetworkFailure.unsupportedConfiguration
            }
            let route = IPv4Network(address: network, length: length)
            if !routes.contains(route.description) { routes.append(route.description) }
        }
        full = count == 0 || routes.contains("0.0.0.0/0")
        networks = full ? ["0.0.0.0/1", "128.0.0.0/1"] : routes
        // OpenConnect passes the gateway's search domain and split-DNS domains when the gateway sends them.
        let offered = ((values["CISCO_DEF_DOMAIN"] ?? "") + " " + (values["CISCO_SPLIT_DNS"] ?? ""))
            .split(whereSeparator: { $0 == " " || $0 == "," }).map { $0.lowercased() }
        guard offered.count <= 16, offered.allSatisfy(validDomain) else {
            throw NetworkFailure.unsupportedConfiguration
        }
        var names = Self.kaistDomains
        for name in offered where !names.contains(name) { names.append(name) }
        domains = names
    }
}

/// A route this helper installs. It is written to the journal before it is installed and leaves the
/// journal only when a routing table read shows it gone.
private struct OwnedRoute {
    let fields: [String: String]
    let target: String
    let kind: String
    let network: IPv4Network
    let interface: String
    let gateway: String?

    init?(_ fields: [String: String]) {
        guard let target = fields["target"], let kind = fields["kind"],
              let interface = fields["interface"], (1...15).contains(interface.utf8.count),
              interface.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }) else { return nil }
        let network: IPv4Network
        if kind == "net" {
            let parts = target.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, validIPv4(String(parts[0])), let length = Int(parts[1]),
                  (0...32).contains(length), validTunnel(interface), fields["gateway"] == nil else { return nil }
            network = IPv4Network(address: String(parts[0]), length: length)
        } else {
            guard kind == "host", validIPv4(target), let gateway = fields["gateway"],
                  validIPv4(gateway), !interface.hasPrefix("utun") else { return nil }
            network = IPv4Network(address: target, length: 32)
        }
        self.fields = fields
        self.target = target
        self.kind = kind
        self.network = network
        self.interface = interface
        gateway = fields["gateway"]
    }

    /// route(8) arguments after "add" or "delete".
    var arguments: [String] {
        if let gateway { return ["-host", target, gateway] }
        return ["-net", target, "-interface", interface]
    }

    /// Only an installed route with the same destination, mask, interface and router is this route.
    /// A route with the same destination elsewhere belongs to someone else, such as a client on another network.
    func isPresent(in table: [RouteEntry]) -> Bool {
        table.contains { $0.installed && $0.network == network && $0.interface == interface && (gateway == nil || $0.gateway == gateway) }
    }
}

/// Installs and removes the tunnel's routes and DNS, recording every route in the journal before it exists, so
/// cleanup removes exactly the routes this helper owns (NET-3, PRG-4).
final class NetworkConfiguration {
    /// Cleanup stops starting deletions after this long, so the helper's lock and launchd's exit limit
    /// are not held up. Routes it did not reach stay in the journal for the next pass.
    static let cleanupBudget: TimeInterval = 8

    private let system: NetworkSystem
    private var routes: [OwnedRoute] = []
    private var loaded = false
    private(set) var cleanupFailure: NetworkFailure?
    private(set) var device: String?
    private(set) var address: String?
    /// The applied tunnel, for status: its DNS servers and whether it carries all traffic.
    private(set) var applied: TunnelConfiguration?

    init(system: NetworkSystem = MacNetworkSystem()) {
        self.system = system
        cleanup()
    }

    private func persist(_ next: [OwnedRoute]) throws {
        do { try system.saveRoutes(next.map(\.fields)) }
        catch { throw NetworkFailure.journalUnavailable }
        routes = next
    }

    private func readTable() throws -> [RouteEntry] {
        do { return try system.routes() }
        catch { throw NetworkFailure.routeObservationFailed }
    }

    /// Record the routes, then install them. A crash or an uncertain command result must not orphan a route,
    /// so the journal names a route before it can exist.
    private func install(_ records: [OwnedRoute], in table: [RouteEntry]) throws {
        try persist(routes + records)
        for record in records { try add(record, in: table) }
    }

    /// route(8) can exit zero on failure, so success is decided by a later table read, not by its exit status.
    private func add(_ record: OwnedRoute, in table: [RouteEntry]) throws {
        // A kernel copy of a broader route for the same single address holds that address's key. It is only a cache.
        if table.contains(where: { $0.cloned && !$0.scoped && $0.network == record.network }) {
            _ = try? system.run("/sbin/route", ["-n", "delete", "-host", IPv4Network.text(record.network.address)])
        }
        do { _ = try system.run("/sbin/route", ["-n", "add"] + record.arguments) }
        catch { throw NetworkFailure.routeInstallFailed }
    }

    /// The route that keeps the VPN server outside the tunnel, as vpnc-script installs it. Without it, a
    /// pushed route that covers the server, such as 143.248.0.0/16, sends OpenConnect's own packets into the tunnel.
    /// Returns nil when an installed host route to the server already exists. That route is someone else's and is kept.
    /// `excluding` names this helper's own earlier server route, which may point at a router that is gone.
    private func serverRoute(to server: String, in table: [RouteEntry], excluding stale: [OwnedRoute] = []) throws -> OwnedRoute? {
        let physical = table.filter { route in !route.interface.hasPrefix("utun") && !stale.contains { $0.isPresent(in: [route]) } }
        guard let current = RoutingTable.route(to: IPv4Network.number(server)!, in: physical) else { throw KVPNError.networkUnavailable }
        if current.network.length == 32 { return nil }
        guard let router = current.gateway,
              let record = OwnedRoute(["kind": "host", "target": server, "gateway": router, "interface": current.interface]) else {
            throw KVPNError.networkUnavailable
        }
        return record
    }

    func apply(_ configuration: TunnelConfiguration) throws {
        cleanup()
        if let cleanupFailure { throw cleanupFailure }
        do {
            let table = try readTable()
            var tunnel: [OwnedRoute] = []
            for network in configuration.networks {
                guard let record = OwnedRoute(["kind": "net", "target": network, "interface": configuration.device]) else {
                    throw NetworkFailure.unsupportedConfiguration
                }
                // An existing route to the same network belongs to someone else, such as another VPN client.
                guard !table.contains(where: { $0.installed && $0.network == record.network }) else { throw NetworkFailure.routeConflict }
                tunnel.append(record)
            }
            // The server route goes first, as in vpnc-script, so no covering route can capture the server meanwhile.
            if let server = try serverRoute(to: configuration.gateway, in: table) { try install([server], in: table) }
            do {
                let configured = try system.run("/sbin/ifconfig", [configuration.device, "inet", configuration.address,
                    configuration.address, "netmask", "255.255.255.255", "mtu", String(configuration.mtu), "up"])
                guard configured.0 == 0 else { throw NetworkFailure.interfaceUnavailable }
            } catch { throw NetworkFailure.interfaceUnavailable }
            device = configuration.device
            address = configuration.address
            try install(tunnel, in: table)
            let result = try readTable()
            guard routes.allSatisfy({ $0.isPresent(in: result) }),
                  let path = RoutingTable.route(to: IPv4Network.number(configuration.gateway)!, in: result),
                  !path.interface.hasPrefix("utun") else { throw NetworkFailure.routeInstallFailed }
            try system.setDNS(configuration.dns, domains: configuration.full ? [] : configuration.domains)
            applied = configuration
        } catch {
            cleanup()
            throw error
        }
    }

    /// Before OpenConnect reconnects, point the server route at the current physical network, as vpnc-script
    /// does for attempt-reconnect. A network change removes the old route or leaves it at a router that is gone,
    /// and then the covering tunnel route would carry the reconnection attempt into the dead tunnel.
    func repairServerRoute() throws {
        guard let applied else { return }
        let table = try readTable()
        let stale = routes.filter { $0.kind == "host" }
        let server = try serverRoute(to: applied.gateway, in: table, excluding: stale)
        if let server, server.isPresent(in: table), stale.contains(where: { $0.fields == server.fields }) { return }
        // Record the new route before it exists. Old records stay until a table read shows them gone.
        try persist(routes.filter { $0.fields != server?.fields } + (server.map { [$0] } ?? []))
        for old in stale where old.fields != server?.fields && old.isPresent(in: table) {
            _ = try? system.run("/sbin/route", ["-n", "delete"] + old.arguments)
        }
        if let server { try add(server, in: table) }
        let result = try readTable()
        try persist(routes.filter { $0.kind == "net" || $0.isPresent(in: result) })
        guard server?.isPresent(in: result) ?? true else { throw NetworkFailure.routeInstallFailed }
    }

    /// Retain ownership until both the OS state and the journal commit confirm cleanup.
    /// A pass that cannot remove everything keeps the rest recorded. A later pass continues from there.
    func cleanup() {
        cleanupFailure = nil
        device = nil
        address = nil
        applied = nil
        do { try system.removeDNS() }
        catch { cleanupFailure = .cleanupPending }
        do {
            if !loaded {
                let saved = try system.loadRoutes()
                let valid = saved.compactMap(OwnedRoute.init)
                guard valid.count == saved.count, valid.count <= 257 else { throw NetworkFailure.ownershipUnreadable }
                routes = valid
                loaded = true
            }
            var remaining = routes
            if !remaining.isEmpty {
                let table = try readTable()
                let deadline = ProcessInfo.processInfo.systemUptime + Self.cleanupBudget
                for record in remaining where record.isPresent(in: table) {
                    guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                    // The table read below decides the outcome. A command error leaves the route recorded.
                    _ = try? system.run("/sbin/route", ["-n", "delete"] + record.arguments)
                }
                let result = try readTable()
                remaining = remaining.filter { $0.isPresent(in: result) }
            }
            // Commit even when nothing is left in memory: a previous failed write may have left stale entries.
            try persist(remaining)
            guard remaining.isEmpty else { throw NetworkFailure.cleanupPending }
        } catch {
            cleanupFailure = error as? NetworkFailure ?? .cleanupPending
        }
    }
}
