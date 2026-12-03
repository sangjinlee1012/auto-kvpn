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
        mtu = Int(values["INTERNAL_IP4_MTU"] ?? "1400") ?? 1400
        guard validTunnel(device), validIPv4(address), validIPv4(gateway),
              !dns.isEmpty, dns.count <= 8, dns.allSatisfy(validIPv4), (576...9000).contains(mtu),
              (values["INTERNAL_IP6_ADDRESS"] ?? "").isEmpty,
              Int(values["CISCO_SPLIT_EXC"] ?? "0") == 0 else {
            throw KVPNError.message("Unsupported VPN network configuration. IPv4 without excluded routes is required.")
        }
        guard let count = Int(values["CISCO_SPLIT_INC"] ?? "0"), (0...256).contains(count) else {
            throw KVPNError.message("Invalid VPN route count.")
        }
        var routes: [String] = []
        for index in 0..<count {
            let prefix = "CISCO_SPLIT_INC_\(index)_"
            guard let network = values[prefix + "ADDR"], validIPv4(network),
                  let length = Int(values[prefix + "MASKLEN"] ?? ""), (0...32).contains(length) else {
                throw KVPNError.message("Invalid VPN route.")
            }
            routes.append("\(network)/\(length)")
        }
        full = count == 0 || routes.contains("0.0.0.0/0")
        networks = full ? ["0.0.0.0/1", "128.0.0.0/1"] : routes
        // OpenConnect passes the gateway's search domain and split-DNS domains when the gateway sends them.
        let offered = ((values["CISCO_DEF_DOMAIN"] ?? "") + " " + (values["CISCO_SPLIT_DNS"] ?? ""))
            .split(whereSeparator: { $0 == " " || $0 == "," }).map { $0.lowercased() }
        guard offered.count <= 16, offered.allSatisfy(validDomain) else {
            throw KVPNError.message("Invalid VPN DNS domain.")
        }
        var names = Self.kaistDomains
        for name in offered where !names.contains(name) { names.append(name) }
        domains = names
    }
}

final class NetworkConfiguration {
    private let system: NetworkSystem
    private var routes: [[String: String]] = []
    private(set) var cleanupIssue: String?
    private(set) var device: String?
    private(set) var address: String?
    /// The applied tunnel, for status: its DNS servers and whether it carries all traffic.
    private(set) var applied: TunnelConfiguration?

    init(system: NetworkSystem = MacNetworkSystem()) {
        self.system = system
        routes = system.loadRoutes()
        cleanup()
    }

    private func persist() throws { try system.saveRoutes(routes) }

    private func add(_ arguments: [String], record: [String: String]) throws {
        let result = try system.run("/sbin/route", ["-n", "add"] + arguments)
        guard result.0 == 0 else { throw KVPNError.message("A VPN route conflicts with an existing route.") }
        routes.append(record)
        try persist()
    }

    func apply(_ configuration: TunnelConfiguration) throws {
        cleanup()
        guard routes.isEmpty else { throw KVPNError.message("Previous VPN routes could not be removed. Disconnect and retry.") }
        do {
            let route = try system.run("/sbin/route", ["-n", "get", configuration.gateway]).1
            let fields = route.split(separator: "\n").reduce(into: [String: String]()) { result, line in
                let pair = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if pair.count == 2 { result[pair[0]] = pair[1] }
            }
            guard let router = fields["gateway"], validIPv4(router),
                  let interface = fields["interface"], !interface.hasPrefix("utun") else {
                throw KVPNError.networkUnavailable
            }
            // A host exception preserves access to the VPN server when the tunnel carries a default route.
            // Existing host routes are left alone instead of being replaced or later deleted.
            if fields["destination"] != configuration.gateway {
                try add(["-host", configuration.gateway, router],
                        record: ["kind": "host", "target": configuration.gateway, "gateway": router, "interface": interface])
            }
            let configured = try system.run("/sbin/ifconfig", [configuration.device, "inet", configuration.address,
                configuration.address, "netmask", "255.255.255.255", "mtu", String(configuration.mtu), "up"])
            guard configured.0 == 0 else { throw KVPNError.message("Could not configure the VPN interface.") }
            device = configuration.device
            address = configuration.address
            for network in configuration.networks {
                try add(["-net", network, "-interface", configuration.device],
                        record: ["kind": "net", "target": network, "interface": configuration.device])
            }
            // An empty supplemental domain means all DNS queries while this tunnel exists.
            // A temporary Dynamic Store value disappears if this helper crashes.
            try system.setDNS(configuration.dns, domains: configuration.full ? [] : configuration.domains)
            applied = configuration
        } catch {
            cleanup()
            throw error
        }
    }

    func cleanup() {
        system.removeDNS()
        cleanupIssue = nil
        var remaining: [[String: String]] = []
        for route in routes.reversed() {
            guard let target = route["target"], let interface = route["interface"],
                  let kind = route["kind"], ["net", "host"].contains(kind) else { continue }
            let probe = target.split(separator: "/").first.map(String.init) ?? target
            let current = (try? system.run("/sbin/route", ["-n", "get", probe]).1) ?? ""
            let currentFields = current.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            guard currentFields.contains("interface: \(interface)") else { continue }
            if let gateway = route["gateway"], !currentFields.contains("gateway: \(gateway)") { continue }
            // Include the recorded interface/gateway so a changed route is never selected by target alone.
            var arguments = ["-n", "delete", "-\(kind)", target]
            if let gateway = route["gateway"] { arguments.append(gateway) }
            else { arguments += ["-interface", interface] }
            if (try? system.run("/sbin/route", arguments).0) != 0 {
                remaining.append(route)
                cleanupIssue = "Some VPN routes could not be removed. Choose Disconnect to retry cleanup."
            }
        }
        routes = remaining.reversed()
        device = nil
        address = nil
        applied = nil
        try? persist()
    }
}
