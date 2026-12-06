// Install only connection-owned routes and temporary DNS. Saved service settings are untouched.
import Foundation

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

/// Canonical destination and mask, so a more-specific route cannot impersonate a recorded route.
private struct IPv4Network: Equatable {
    let address: UInt32
    let mask: UInt32

    init(address: String, length: Int) {
        mask = length == 0 ? 0 : UInt32.max << (32 - length)
        self.address = Self.number(address)! & mask
    }

    init?(destination: String, mask: String) {
        guard let address = Self.number(destination), let bits = Self.number(mask),
              (~bits & (~bits &+ 1)) == 0 else { return nil }
        self.address = address & bits
        self.mask = bits
    }

    static func number(_ text: String) -> UInt32? {
        if text == "default" { return 0 }
        guard validIPv4(text) else { return nil }
        return text.split(separator: ".").reduce(UInt32(0)) { ($0 << 8) | UInt32($1)! }
    }

    var description: String {
        let octets = [24, 16, 8, 0].map { String((address >> $0) & 255) }.joined(separator: ".")
        return "\(octets)/\(mask.nonzeroBitCount)"
    }
}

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

    func owns(_ observation: RouteObservation?) -> Bool {
        guard let observation, observation.network == network, observation.interface == interface else { return false }
        return gateway == nil || observation.gateway == gateway
    }
}

private struct RouteObservation {
    let network: IPv4Network
    let interface: String
    let gateway: String?

    /// route(8) can exit zero on failure. Require its actual destination/mask/interface evidence.
    static func parse(_ output: String) throws -> RouteObservation? {
        if output.trimmingCharacters(in: .whitespacesAndNewlines) == "route: writing to routing socket: not in table" { return nil }
        let fields = output.split(separator: "\n").reduce(into: [String: String]()) { result, line in
            let pair = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pair.count == 2 { result[pair[0]] = pair[1] }
        }
        guard let destination = fields["destination"], let interface = fields["interface"], !interface.isEmpty,
              let flags = fields["flags"] else { throw NetworkFailure.routeObservationFailed }
        let host = flags.trimmingCharacters(in: CharacterSet(charactersIn: "<>")).split(separator: ",").contains("HOST")
        guard let network = IPv4Network(destination: destination, mask: host ? "255.255.255.255" : (fields["mask"] ?? "")) else {
            throw NetworkFailure.routeObservationFailed
        }
        return RouteObservation(network: network, interface: interface, gateway: fields["gateway"])
    }
}

final class NetworkConfiguration {
    private let system: NetworkSystem
    private var routes: [OwnedRoute] = []
    private var loaded = false
    private(set) var cleanupFailure: NetworkFailure?
    var cleanupIssue: String? { cleanupFailure?.localizedDescription }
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

    private func lookup(_ target: String, kind: String? = nil) throws -> RouteObservation? {
        let arguments = ["-n", "get"] + (kind.map { ["-" + $0] } ?? []) + [target]
        do {
            let observed = try RouteObservation.parse(system.run("/sbin/route", arguments).1)
            if let observed {
                guard let address = IPv4Network.number(String(target.split(separator: "/")[0])),
                      address & observed.network.mask == observed.network.address else { throw NetworkFailure.routeObservationFailed }
            }
            return observed
        }
        catch { throw NetworkFailure.routeObservationFailed }
    }

    private func add(_ arguments: [String], record: OwnedRoute) throws {
        guard try lookup(record)?.network != record.network else { throw NetworkFailure.routeConflict }
        // Write intent first. A crash or uncertain command result must not orphan an installed route.
        try persist(routes + [record])
        do { _ = try system.run("/sbin/route", ["-n", "add"] + arguments) }
        catch { throw NetworkFailure.routeInstallFailed }
        guard record.owns(try lookup(record)) else {
            try persist(Array(routes.dropLast()))
            throw NetworkFailure.routeInstallFailed
        }
    }

    /// A more-specific route can hide the recorded prefix. It proves neither presence nor absence.
    private func lookup(_ record: OwnedRoute) throws -> RouteObservation? {
        let observed = try lookup(record.target, kind: record.kind)
        if let observed, observed.network.mask.nonzeroBitCount > record.network.mask.nonzeroBitCount {
            throw NetworkFailure.routeObservationFailed
        }
        return observed
    }

    func apply(_ configuration: TunnelConfiguration) throws {
        cleanup()
        if let cleanupFailure { throw cleanupFailure }
        do {
            guard let route = try lookup(configuration.gateway), let router = route.gateway, validIPv4(router),
                  !route.interface.hasPrefix("utun") else { throw KVPNError.networkUnavailable }
            // Existing host routes are preserved. Only an exception created here belongs to this tunnel.
            if route.network != IPv4Network(address: configuration.gateway, length: 32) {
                guard let record = OwnedRoute(["kind": "host", "target": configuration.gateway, "gateway": router, "interface": route.interface]) else {
                    throw NetworkFailure.routeObservationFailed
                }
                try add(["-host", configuration.gateway, router], record: record)
            }
            do {
                let configured = try system.run("/sbin/ifconfig", [configuration.device, "inet", configuration.address,
                    configuration.address, "netmask", "255.255.255.255", "mtu", String(configuration.mtu), "up"])
                guard configured.0 == 0 else { throw NetworkFailure.interfaceUnavailable }
            } catch { throw NetworkFailure.interfaceUnavailable }
            device = configuration.device
            address = configuration.address
            for network in configuration.networks {
                guard let record = OwnedRoute(["kind": "net", "target": network, "interface": configuration.device]) else {
                    throw NetworkFailure.unsupportedConfiguration
                }
                try add(["-net", network, "-interface", configuration.device], record: record)
            }
            try system.setDNS(configuration.dns, domains: configuration.full ? [] : configuration.domains)
            applied = configuration
        } catch {
            cleanup()
            throw error
        }
    }

    /// Retain ownership until both the OS state and the journal commit confirm cleanup.
    /// A failing command stops this pass. A later pass continues without repeating successful deletions.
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
            let deadline = ProcessInfo.processInfo.systemUptime + 3
            // Remove more-specific owned routes first so they cannot hide a broader owned route.
            for record in routes.sorted(by: { $0.network.mask.nonzeroBitCount > $1.network.mask.nonzeroBitCount }) {
                guard ProcessInfo.processInfo.systemUptime < deadline else { throw NetworkFailure.cleanupPending }
                let observed = try lookup(record)
                if record.owns(observed) {
                    var arguments = ["-n", "delete", "-\(record.kind)", record.target]
                    if let gateway = record.gateway { arguments.append(gateway) }
                    else { arguments += ["-interface", record.interface] }
                    guard ProcessInfo.processInfo.systemUptime < deadline else { throw NetworkFailure.cleanupPending }
                    _ = try system.run("/sbin/route", arguments)
                    guard ProcessInfo.processInfo.systemUptime < deadline else { throw NetworkFailure.cleanupPending }
                    guard !record.owns(try lookup(record)) else { throw NetworkFailure.cleanupPending }
                }
                try persist(routes.filter { $0.fields != record.fields })
            }
            // Also test persistence when no route is left in memory after a previous failed write.
            try persist(routes)
        } catch {
            cleanupFailure = error as? NetworkFailure ?? .cleanupPending
        }
    }
}
