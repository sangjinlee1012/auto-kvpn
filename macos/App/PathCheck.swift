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

/// The physical network this Mac uses now, from the System Configuration store.
struct NetworkObservation: Equatable {
    /// Network service name as System Settings shows it, such as "Wi-Fi".
    var service: String
    var interface: String
    /// Usable IPv4 address. Nil when the network gave none, or only a self-assigned 169.254 address.
    var address: String?
    var dnsServers: [String] = []
    /// Another service of the same hardware port that holds saved settings this one lacks. A dock
    /// plugged into a different Mac port appears as a new service, without the settings saved earlier.
    var siblingWithSettings: String?
    var siblingDNS: [String] = []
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
    /// The last address that answered, to tell a failing DNS from a missing internet.
    private var knownCaptiveAddress: sockaddr_in?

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
                Probe.connect($0[0], port: 443, interface: network.interface, timeout: 5)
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
        let captive: sockaddr_in
        switch Probe.resolve(Self.captiveHost, timeout: 5) {
        case .success(let addresses):
            captive = addresses[0]
        case .failure(let failure):
            // Names fail. A known address that still answers means only DNS is broken.
            guard let known = knownCaptiveAddress else { return .dnsNotAnswering(failure) }
            switch Probe.connect(known, port: 80, interface: network.interface, timeout: 3) {
            case .success: return .dnsNotAnswering(failure)
            case .failure(let unreachable): return .unreachable(unreachable)
            }
        }
        switch Probe.captiveCheck(captive, host: Self.captiveHost, interface: network.interface, timeout: 5) {
        case .success(let milliseconds):
            knownCaptiveAddress = captive
            return .reachable(milliseconds: milliseconds)
        case .portal:
            return .captivePortal
        case .failed(let failure):
            return .unreachable(failure)
        }
    }
}

/// Reads the primary IPv4 network, or the first connected service that has no usable address.
func currentNetwork(store: SCDynamicStore) -> NetworkObservation? {
    guard let preferences = SCPreferencesCreate(nil, "Auto KVPN path check" as CFString, nil),
          let set = SCNetworkSetCopyCurrent(preferences),
          let order = SCNetworkSetGetServiceOrder(set) as? [String] else { return nil }
    let services = order.compactMap { SCNetworkServiceCopy(preferences, $0 as CFString) }.filter { SCNetworkServiceGetEnabled($0) }
    func value(_ key: String) -> [String: Any] { SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] ?? [:] }
    let primary = value("State:/Network/Global/IPv4")["PrimaryService"] as? String
    func describe(_ service: SCNetworkService) -> NetworkObservation? {
        guard let interface = SCNetworkServiceGetInterface(service),
              let device = SCNetworkInterfaceGetBSDName(interface) as String? else { return nil }
        let id = serviceID(service)
        let addresses = value("State:/Network/Service/\(id)/IPv4")["Addresses"] as? [String] ?? []
        let usable = addresses.first { validIPv4($0) && !$0.hasPrefix("169.254.") }
        // Saved DNS servers replace the ones the network offers, as configd merges them.
        let mine = savedSettings(service)
        let offered = value("State:/Network/Service/\(id)/DNS")["ServerAddresses"] as? [String] ?? []
        var observation = NetworkObservation(service: SCNetworkServiceGetName(service) as String? ?? device, interface: device,
                                             address: usable, dnsServers: mine.dns.isEmpty ? offered : mine.dns)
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
