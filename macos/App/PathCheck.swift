// The connection path from this Mac to KAIST, and the first link of it that is broken.
// Every check is one small probe. Nothing here changes a network setting.
import Foundation
import SystemConfiguration
import Darwin

/// One link of the path, in the order traffic depends on them.
enum PathLink: String, CaseIterable {
    case network, internet, server, signIn = "sign-in", tunnel, kaist

    var title: String {
        switch self {
        case .network: return "Network"
        case .internet: return "Internet"
        case .server: return "KVPN server"
        case .signIn: return "Sign-in"
        case .tunnel: return "Tunnel"
        case .kaist: return "KAIST"
        }
    }
}

/// How the physical network carries IPv4, one closed set that the path checks and the network observer map from.
/// It decides which family a probe tries first and what identifies the network.
enum IPv4Service: Equatable {
    /// The network gave this Mac an IPv4 address of its own.
    case native
    /// The address is macOS's 464XLAT translator's, from the IPv4 Service Continuity Prefix 192.0.0.0/29
    /// (RFC 7335): the network is IPv6-only, and IPv4 packets leave as IPv6 through the carrier's NAT64.
    case translated
    /// Only a self-assigned 169.254 address: the Mac asked for IPv4 and no DHCP server answered.
    case selfAssigned
    /// No IPv4 address at all.
    case absent

    /// The best of `addresses`, the IPv4 addresses the System Configuration store lists for the service.
    init(addresses: [String]) {
        let numbers = addresses.filter(validIPv4).map { $0.split(separator: ".").reduce(UInt32(0)) { ($0 << 8) | UInt32($1)! } }
        let usable = numbers.filter { $0 >> 16 != 0xa9fe }
        if usable.contains(where: { $0 >> 3 != 0xc000_0000 >> 3 }) { self = .native }
        else if !usable.isEmpty { self = .translated }
        else if !numbers.isEmpty { self = .selfAssigned }
        else { self = .absent }
    }

    /// The family a probe tries first: the network's own IPv4 where it has one, otherwise IPv6, which then
    /// carries IPv4 through the translator anyway.
    var preferredFamily: AddressFamily { self == .native ? .ipv4 : .ipv6 }
}

/// The physical network this Mac uses now, from the System Configuration store.
struct NetworkObservation: Equatable {
    /// Network service name as System Settings shows it, such as "Wi-Fi".
    var service: String
    var interface: String
    /// A usable address: the network's own IPv4 address, otherwise a global IPv6 address, otherwise the
    /// translator's IPv4 address. Nil when the network gave none, or only self-assigned and link-local ones.
    /// `ipv4` says which kind of IPv4 the network has.
    var address: String?
    var dnsServers: [String] = []
    /// Another service of the same hardware port that holds saved settings this one lacks. A dock
    /// plugged into a different Mac port appears as a new service, without the settings saved earlier.
    var siblingWithSettings: String?
    var siblingDNS: [String] = []
    var ipv4: IPv4Service = .native

    /// The usable address and IPv4 service of a network service with these IPv4 and IPv6 addresses.
    static func usable(ipv4 v4: [String], ipv6 v6: [String]) -> (address: String?, ipv4: IPv4Service) {
        let service = IPv4Service(addresses: v4)
        let own = v4.first { IPv4Service(addresses: [$0]) == .native }
        let global = v6.lazy.compactMap(canonicalIPv6).first
        let translated = v4.first { IPv4Service(addresses: [$0]) == .translated }
        return (own ?? global ?? translated, service)
    }
}

/// What the internet check found on the physical network.
enum InternetObservation: Equatable {
    case reachable(milliseconds: Double)
    /// The network answers web requests with its own page: a captive portal sign-in.
    case captivePortal
    case noDNSServer
    /// Names do not resolve, for this reason, while a known address may still answer.
    case dnsNotAnswering(ProbeFailure)
    case unreachable(ProbeFailure)
}

/// Whether the KVPN server accepted a connection over the physical network.
enum ServerObservation: Equatable {
    case reachable(milliseconds: Double)
    case unreachable(ProbeFailure)
}

/// Links 1 to 3, checked before every sign-in so that no SMS code is requested while the server cannot be reached.
/// Each probe resolves names in both families and connects in the family the network offers first, so a network
/// without its own IPv4, such as a phone hotspot with NAT64, is checked over IPv6 (REC-7).
struct PathReport: Equatable {
    var network: NetworkObservation?
    var internet: InternetObservation?
    var server: ServerObservation?

    /// The gateway is authoritative for starting sign-in. The Apple check is supporting evidence,
    /// not a prerequisite: a blocked check endpoint does not prove KVPN is unavailable.
    var problem: Problem? {
        guard let network else { return .noNetwork }
        let name = network.service
        guard network.address != nil else { return .noAddress(service: name, savedOn: network.siblingWithSettings) }
        if case .reachable? = server { return nil }
        // A self-assigned IPv4 address means no DHCP server answered. IPv6 may still reach the internet, but with
        // the KVPN server silent, the missing address is the first broken link.
        if network.ipv4 == .selfAssigned { return .noAddress(service: name, savedOn: network.siblingWithSettings) }
        switch internet {
        case .captivePortal?: return .captivePortal(service: name)
        case .noDNSServer?: return .noDNSServer(service: name, savedOn: network.siblingWithSettings, savedDNS: network.siblingDNS)
        case .dnsNotAnswering?: return .dnsNotAnswering(service: name, servers: network.dnsServers)
        case .unreachable?: return .internetUnreachable(service: name)
        case .reachable?, nil: break
        }
        if case .unreachable? = server { return .serverUnreachable }
        return .serverUnconfirmed
    }

    /// Why each link that failed failed, one sentence each, for the diagnostic messages. Empty when none failed.
    var failureReasons: [String] {
        guard let network else { return [] }
        let route = "over \(network.interface)"
        var reasons: [String] = []
        switch internet {
        case .dnsNotAnswering(let failure)?:
            reasons.append("Internet check: " + failure.sentence(asking: PathChecker.captiveHost, route: route))
        case .unreachable(let failure)?:
            reasons.append("Internet check: " + failure.sentence(asking: PathChecker.captiveHost, route: route))
        default: break
        }
        if case .unreachable(let failure)? = server {
            reasons.append("KVPN server check: " + failure.sentence(asking: PathChecker.gateway, route: route))
        }
        return reasons
    }
}

/// Runs probes serially off the main thread. New requests during a probe get a fresh subsequent probe.
final class PathChecker {
    static let gateway = "kvpn.kaist.ac.kr"
    static let captiveHost = "captive.apple.com"
    private let queue = DispatchQueue(label: "local.auto-kvpn.path")
    private let store = SCDynamicStoreCreate(nil, "Auto KVPN path check" as CFString, nil, nil)
    private var waiting: [(PathReport) -> Void] = []
    private var checking = false
    private let probeOverride: (() -> PathReport)?
    /// The last addresses that answered, to tell a failing DNS from a missing internet.
    private var knownCaptiveAddresses: [ProbeAddress] = []

    init(probe: (() -> PathReport)? = nil) { probeOverride = probe }

    /// Invalidated callers already reject late results. Drop their queued work as well.
    func invalidate() { waiting.removeAll() }

    /// Check links 1 to 3. Probes bind to the physical interface so a running tunnel cannot hide a broken network.
    func check(completion: @escaping (PathReport) -> Void) {
        waiting.append(completion)
        startNextCheck()
    }

    private func startNextCheck() {
        guard !checking, !waiting.isEmpty else { return }
        checking = true
        let callbacks = waiting
        waiting.removeAll()
        queue.async { [self] in
            let report = probeOverride?() ?? probe()
            DispatchQueue.main.async { [self] in
                checking = false
                callbacks.forEach { $0(report) }
                startNextCheck()
            }
        }
    }

    private func probe() -> PathReport {
        let network = store.flatMap { currentNetwork(store: $0) }
        return Self.probe(network: network, internet: internet, server: { network in
            let outcome = Probe.resolve(Self.gateway, timeout: 5).flatMap {
                Probe.connect($0, preferring: network.ipv4.preferredFamily, port: 443, interface: network.interface, timeout: 5)
            }
            switch outcome {
            case .success(let time): return .reachable(milliseconds: time)
            case .failure(let failure): return .unreachable(failure)
            }
        })
    }

    /// Independent observations are collected even when the auxiliary endpoint fails.
    static func probe(network: NetworkObservation?, internet: (NetworkObservation) -> InternetObservation,
                      server: (NetworkObservation) -> ServerObservation) -> PathReport {
        guard let network, network.address != nil else { return PathReport(network: network) }
        let gateway = server(network)
        return PathReport(network: network, internet: internet(network), server: gateway)
    }

    private func internet(_ network: NetworkObservation) -> InternetObservation {
        if network.dnsServers.isEmpty {
            return .noDNSServer
        }
        let family = network.ipv4.preferredFamily
        let captive: [ProbeAddress]
        switch Probe.resolve(Self.captiveHost, timeout: 5) {
        case .success(let addresses):
            captive = addresses
        case .failure(let failure):
            // Names fail. A known address that still answers means only DNS is broken.
            guard !knownCaptiveAddresses.isEmpty else { return .dnsNotAnswering(failure) }
            switch Probe.connect(knownCaptiveAddresses, preferring: family, port: 80, interface: network.interface, timeout: 3) {
            case .success: return .dnsNotAnswering(failure)
            case .failure(let unreachable): return .unreachable(unreachable)
            }
        }
        switch Probe.captiveCheck(captive, preferring: family, host: Self.captiveHost, interface: network.interface, timeout: 5) {
        case .success(let milliseconds):
            knownCaptiveAddresses = captive
            return .reachable(milliseconds: milliseconds)
        case .portal:
            return .captivePortal
        case .failed(let failure):
            return .unreachable(failure)
        }
    }
}

/// Reads the primary network, IPv4's or, on a network without IPv4, IPv6's, or the first connected service that has
/// no usable address.
func currentNetwork(store: SCDynamicStore) -> NetworkObservation? {
    guard let preferences = SCPreferencesCreate(nil, "Auto KVPN path check" as CFString, nil),
          let set = SCNetworkSetCopyCurrent(preferences),
          let order = SCNetworkSetGetServiceOrder(set) as? [String] else { return nil }
    let services = order.compactMap { SCNetworkServiceCopy(preferences, $0 as CFString) }.filter { SCNetworkServiceGetEnabled($0) }
    func value(_ key: String) -> [String: Any] { SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] ?? [:] }
    let primary = value("State:/Network/Global/IPv4")["PrimaryService"] as? String
        ?? value("State:/Network/Global/IPv6")["PrimaryService"] as? String
    func describe(_ service: SCNetworkService) -> NetworkObservation? {
        guard let interface = SCNetworkServiceGetInterface(service),
              let device = SCNetworkInterfaceGetBSDName(interface) as String? else { return nil }
        let id = serviceID(service)
        let usable = NetworkObservation.usable(ipv4: value("State:/Network/Service/\(id)/IPv4")["Addresses"] as? [String] ?? [],
                                               ipv6: value("State:/Network/Service/\(id)/IPv6")["Addresses"] as? [String] ?? [])
        // Saved DNS servers replace the ones the network offers, as configd merges them.
        let mine = savedSettings(service)
        let offered = value("State:/Network/Service/\(id)/DNS")["ServerAddresses"] as? [String] ?? []
        var observation = NetworkObservation(service: SCNetworkServiceGetName(service) as String? ?? device, interface: device,
                                             address: usable.address, dnsServers: mine.dns.isEmpty ? offered : mine.dns,
                                             ipv4: usable.ipv4)
        // A sibling: same hardware port, different service, with saved addresses or DNS this one lacks.
        let port = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?
        for other in services where serviceID(other) != id {
            guard let otherInterface = SCNetworkServiceGetInterface(other),
                  SCNetworkInterfaceGetLocalizedDisplayName(otherInterface) as String? == port else { continue }
            let saved = savedSettings(other)
            if (saved.manualAddress && !mine.manualAddress) || (!saved.dns.isEmpty && mine.dns.isEmpty) {
                observation.siblingWithSettings = SCNetworkServiceGetName(other) as String?
                observation.siblingDNS = saved.dns
                break
            }
        }
        return observation
    }
    if let primary, let service = services.first(where: { serviceID($0) == primary }) {
        return describe(service)
    }
    // No primary service: report the first one whose link is up, so "no address" names it.
    for service in services {
        guard let interface = SCNetworkServiceGetInterface(service),
              let device = SCNetworkInterfaceGetBSDName(interface) as String?,
              value("State:/Network/Interface/\(device)/Link")["Active"] as? Bool == true else { continue }
        return describe(service)
    }
    return nil
}

private func serviceID(_ service: SCNetworkService) -> String { SCNetworkServiceGetServiceID(service) as String? ?? "" }

private func savedSettings(_ service: SCNetworkService) -> (manualAddress: Bool, dns: [String]) {
    func configuration(_ type: CFString) -> [String: Any] {
        guard let item = SCNetworkServiceCopyProtocol(service, type) else { return [:] }
        return SCNetworkProtocolGetConfiguration(item) as? [String: Any] ?? [:]
    }
    let method = configuration(kSCNetworkProtocolTypeIPv4)[kSCPropNetIPv4ConfigMethod as String] as? String
    let dns = configuration(kSCNetworkProtocolTypeDNS)[kSCPropNetDNSServerAddresses as String] as? [String] ?? []
    return (method == kSCValNetIPv4ConfigMethodManual as String, dns)
}

/// What identifies the network the Mac is on, so the network observer reports a move between networks and not a
/// path update within one. IPv4's interface, router and addresses identify a network that has its own IPv4. On a
/// network without it, the translator's 192.0.0.1 and 192.0.0.2 are the same on every network, so the IPv6 router
/// and the /64 prefixes of the global IPv6 addresses are added. Only the prefixes count, because macOS replaces its
/// temporary IPv6 addresses within one network every day.
enum NetworkSignature {
    /// `ipv4` and `ipv6` are the System Configuration store's `State:/Network/Global/IPv4` and `IPv6` values, and
    /// `ipv4Addresses` and `ipv6Addresses` the primary interface's addresses of each family.
    static func of(status: String, ipv4: [String: Any], ipv4Addresses: [String], ipv6: [String: Any], ipv6Addresses: [String]) -> String {
        let interface = ipv4["PrimaryInterface"] as? String ?? ipv6["PrimaryInterface"] as? String ?? ""
        let router = ipv4["Router"] as? String ?? ""
        let signature = "\(status):\(interface):\(router):\(ipv4Addresses)"
        guard IPv4Service(addresses: ipv4Addresses) != .native else { return signature }
        let prefixes = Set(ipv6Addresses.compactMap(canonicalIPv6).compactMap { text -> String? in
            var address = in6_addr()
            guard inet_pton(AF_INET6, text, &address) == 1 else { return nil }
            return withUnsafeBytes(of: address) { $0.prefix(8).map { String(format: "%02x", $0) }.joined() }
        }).sorted()
        return signature + ":\(ipv6["Router"] as? String ?? ""):\(prefixes)"
    }
}
