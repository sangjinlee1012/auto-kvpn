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

/// What the person can do about a broken link. The status panel offers the action and CLI status names it.
enum Fix: String {
    case enterCode = "enter-code"
    case fullDiskAccess = "full-disk-access"
    case messages
    case account
    case signInPage = "sign-in-page"
    case networkSettings = "network-settings"
    case repairHelper = "repair-helper"
    case reinstall
    case replaceSession = "replace-session"
    case restartReplacement = "restart-replacement"

    var title: String {
        switch self {
        case .enterCode: return "Enter Verification Code…"
        case .fullDiskAccess: return "Open Full Disk Access Settings…"
        case .messages: return "Open Messages"
        case .account: return "Open Account Settings…"
        case .signInPage: return "Open Network Sign-in Page"
        case .networkSettings: return "Open Network Settings…"
        case .repairHelper: return "Repair Installation…"
        case .reinstall: return "Open Installation Help"
        case .replaceSession: return "Replace Other Session"
        case .restartReplacement: return "Sign In Again"
        }
    }
}

/// The first broken link, said in one sentence.
struct Finding: Equatable {
    let link: PathLink
    let sentence: String
    var fix: Fix? = nil
    /// True when Auto KVPN keeps trying without requiring a user action.
    var waiting = false
    /// How long the finding must last before a notification is shown. Nil: never notify.
    var notifyAfter: TimeInterval? = 0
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

enum InternetObservation: Equatable {
    case reachable(milliseconds: Double)
    /// The network answers web requests with its own page: a captive portal sign-in.
    case captivePortal
    case noDNSServer
    case dnsNotAnswering
    case unreachable
}

enum ServerObservation: Equatable {
    case reachable(milliseconds: Double)
    case unreachable
}

/// Links 1 to 3, checked before every sign-in so that no SMS code is requested while the server cannot be reached.
struct PathReport: Equatable {
    var network: NetworkObservation?
    var internet: InternetObservation?
    var server: ServerObservation?

    /// The gateway is authoritative for starting sign-in. The Apple check is supporting evidence,
    /// not a prerequisite: a blocked check endpoint does not prove KVPN is unavailable.
    var finding: Finding? {
        guard let network else {
            return Finding(link: .network, sentence: "No network. Auto KVPN connects when this Mac joins Wi-Fi or Ethernet.",
                           waiting: true, notifyAfter: nil)
        }
        let name = "“\(network.service)”"
        guard network.address != nil else {
            if let sibling = network.siblingWithSettings {
                return Finding(link: .network, sentence: "\(name) got no address. Its saved settings are on “\(sibling)”, "
                    + "which happens when a dock is plugged into a different port of the Mac. Use the port used before, "
                    + "or give \(name) the same settings.", fix: .networkSettings, notifyAfter: 60)
            }
            return Finding(link: .network, sentence: "\(name) is connected but got no address from the network.",
                           fix: .networkSettings, waiting: true, notifyAfter: 60)
        }
        if case .reachable? = server { return nil }
        switch internet {
        case .captivePortal?:
            return Finding(link: .internet, sentence: "\(name) asks you to sign in to it before it allows internet access.",
                           fix: .signInPage, notifyAfter: 0)
        case .noDNSServer?:
            var sentence = "\(name) has no DNS server, so no name can be looked up."
            if let sibling = network.siblingWithSettings, !network.siblingDNS.isEmpty {
                sentence += " “\(sibling)” has \(network.siblingDNS.joined(separator: " and ")) saved, which happens when "
                    + "a dock is plugged into a different port of the Mac."
            }
            return Finding(link: .internet, sentence: sentence, fix: .networkSettings, notifyAfter: 60)
        case .dnsNotAnswering?:
            let servers = network.dnsServers.isEmpty ? "" : " (\(network.dnsServers.joined(separator: ", ")))"
            return Finding(link: .internet, sentence: "The connectivity-check name could not be resolved on \(name)\(servers), and KVPN is not reachable yet.",
                           fix: .networkSettings, notifyAfter: 60)
        case .unreachable?:
            return Finding(link: .internet, sentence: "Neither the connectivity check nor KVPN answered on \(name). Auto KVPN keeps trying. You can also choose another network.",
                           fix: .networkSettings, waiting: true, notifyAfter: 60)
        case .reachable?, nil: break
        }
        if server == .unreachable {
            return Finding(link: .server, sentence: "The KVPN server does not answer from this network. KAIST may be down, "
                + "or this network may block VPNs. Auto KVPN keeps trying.", waiting: true, notifyAfter: 180)
        }
        return Finding(link: .server, sentence: "KVPN reachability has not been confirmed yet. Auto KVPN keeps checking.",
                       waiting: true, notifyAfter: 180)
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
            if let address = Probe.resolve(Self.gateway, timeout: 5)?.first,
               let time = Probe.connect(address, port: 443, interface: network.interface, timeout: 5) {
                return .reachable(milliseconds: time)
            }
            return .unreachable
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
        guard let captive = Probe.resolve(Self.captiveHost, timeout: 5)?.first else {
            // Names fail. A known address that still answers means only DNS is broken.
            if let known = knownCaptiveAddress, Probe.connect(known, port: 80, interface: network.interface, timeout: 3) != nil {
                return .dnsNotAnswering
            }
            return knownCaptiveAddress == nil ? .dnsNotAnswering : .unreachable
        }
        switch Probe.captiveCheck(captive, host: Self.captiveHost, interface: network.interface, timeout: 5) {
        case .success(let milliseconds):
            knownCaptiveAddress = captive
            return .reachable(milliseconds: milliseconds)
        case .portal:
            return .captivePortal
        case .failed:
            return .unreachable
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

/// Small bounded network probes with BSD sockets. IPv4 only, like the tunnel.
enum Probe {
    enum CaptiveResult { case success(Double), portal, failed }
    // getaddrinfo cannot be cancelled. Limit abandoned resolver calls if the system resolver hangs.
    private static let resolverSlots = DispatchSemaphore(value: 2)

    /// The system resolver, abandoned after `timeout`. A resolver that hangs finishes on its own thread later.
    static func resolve(_ host: String, timeout: TimeInterval) -> [sockaddr_in]? {
        guard resolverSlots.wait(timeout: .now()) == .success else { return nil }
        final class Answer: @unchecked Sendable { var addresses: [sockaddr_in]? }
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            defer { resolverSlots.signal() }
            var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                                 ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
            var list: UnsafeMutablePointer<addrinfo>?
            if getaddrinfo(host, nil, &hints, &list) == 0 {
                var found: [sockaddr_in] = []
                var item = list
                while let current = item {
                    if let address = current.pointee.ai_addr, current.pointee.ai_family == AF_INET {
                        found.append(address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee })
                    }
                    item = current.pointee.ai_next
                }
                freeaddrinfo(list)
                answer.addresses = found.isEmpty ? nil : found
            }
            done.signal()
        }
        return done.wait(timeout: .now() + timeout) == .success ? answer.addresses : nil
    }

    /// TCP handshake time in milliseconds, or nil. `interface` binds the socket, bypassing VPN routes.
    static func connect(_ address: sockaddr_in, port: UInt16, interface: String?, timeout: TimeInterval) -> Double? {
        guard let socket = openSocket(SOCK_STREAM, interface: interface) else { return nil }
        defer { close(socket) }
        return handshake(socket, address, port: port, timeout: timeout)
    }

    /// Apple's captive-portal check: a network that answers with anything but "Success" holds a sign-in page.
    static func captiveCheck(_ address: sockaddr_in, host: String, interface: String?, timeout: TimeInterval) -> CaptiveResult {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        guard let socket = openSocket(SOCK_STREAM, interface: interface) else { return .failed }
        defer { close(socket) }
        guard let time = handshake(socket, address, port: 80, timeout: timeout) else { return .failed }
        let request = "GET /hotspot-detect.html HTTP/1.0\r\nHost: \(host)\r\nUser-Agent: CaptiveNetworkSupport\r\n\r\n"
        guard send(socket, request, request.utf8.count, 0) == request.utf8.count else { return .failed }
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 2048)
        while response.count < 16_384 {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return .failed }
            var bound = timeval(tv_sec: Int(remaining), tv_usec: Int32((remaining - floor(remaining)) * 1e6))
            guard setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &bound, socklen_t(MemoryLayout<timeval>.size)) == 0 else { return .failed }
            let count = recv(socket, &buffer, buffer.count, 0)
            if count <= 0 { break }
            response.append(contentsOf: buffer.prefix(count))
        }
        guard !response.isEmpty else { return .failed }
        let text = String(decoding: response, as: UTF8.self)
        return text.hasPrefix("HTTP/1.") && text.contains(" 200 ") && text.contains("<TITLE>Success</TITLE>")
            ? .success(time) : .portal
    }

    /// Try the offered resolvers through the actual utun interface within one total time budget.
    /// Binding prevents a working physical-network route from disguising a broken VPN route.
    static func dnsRoundTrip(servers: [String], interface: String, timeout: TimeInterval) -> Double? {
        guard validTunnel(interface), !servers.isEmpty else { return nil }
        let end = ProcessInfo.processInfo.systemUptime + timeout
        for (index, server) in servers.enumerated() {
            let remaining = end - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return nil }
            let share = remaining / Double(servers.count - index)
            if let time = dnsRoundTrip(server: server, interface: interface, timeout: share) { return time }
        }
        return nil
    }

    /// Compare the same DNS request and endpoint on two interfaces. This measures route difference,
    /// not isolated encryption cost. Failure on either path leaves the comparison unavailable.
    static func compareRoutes(server: String, tunnel: String, physical: String, timeout: TimeInterval = 3,
                              measure: @escaping @Sendable (String, String, TimeInterval) -> Double? = { dnsRoundTrip(server: $0, interface: $1, timeout: $2) })
        -> (viaVPN: Double?, direct: Double?) {
        guard validIPv4(server), validTunnel(tunnel), !validTunnel(physical), if_nametoindex(physical) != 0 else { return (nil, nil) }
        let readings = RouteMeasurements()
        DispatchQueue.concurrentPerform(iterations: 2) { index in
            let value = measure(server, index == 0 ? tunnel : physical, timeout)
            readings.set(value, at: index)
        }
        return readings.pair
    }

    /// Ask one resolver about kaist.ac.kr through `interface`. UDP can lose one datagram, so the question is
    /// sent up to `attempts` times, evenly spread over `timeout`. Each copy has its own ID, and the time is
    /// measured from the copy that was answered.
    static func dnsRoundTrip(server: String, interface: String, timeout: TimeInterval, port: UInt16 = 53,
                             attempts: Int = 3) -> Double? {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, server, &address.sin_addr) == 1,
              let socket = openSocket(SOCK_DGRAM, interface: interface) else { return nil }
        defer { close(socket) }
        // A connected datagram socket only accepts replies from the requested server and port.
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return nil }
        let start = DispatchTime.now().uptimeNanoseconds
        let interval = UInt64(timeout * 1e9) / UInt64(max(1, attempts))
        var sent: [(query: [UInt8], at: UInt64)] = []
        var reply = [UInt8](repeating: 0, count: 512)
        for attempt in 1...max(1, attempts) {
            let id = UInt16.random(in: 0...UInt16.max)
            var query: [UInt8] = [UInt8(id >> 8), UInt8(id & 0xff), 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]
            for label in ["kaist", "ac", "kr"] { query.append(UInt8(label.utf8.count)); query += Array(label.utf8) }
            query += [0, 0, 1, 0, 1]
            let sentAt = DispatchTime.now().uptimeNanoseconds
            guard send(socket, query, query.count, 0) == query.count else { return nil }
            sent.append((query, sentAt))
            let resend = start + interval * UInt64(attempt)
            while true {
                let now = DispatchTime.now().uptimeNanoseconds
                guard now < resend else { break }
                var descriptor = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
                let ready = poll(&descriptor, 1, max(1, Int32((resend - now) / 1_000_000)))
                guard ready >= 0 else { return nil }
                guard ready == 1 else { break }
                // An ICMP error on the connected socket ends this copy, not the whole check.
                let count = recv(socket, &reply, reply.count, 0)
                guard count > 0 else { break }
                let answer = Array(reply.prefix(count))
                if let asked = sent.first(where: { isDNSAnswer(answer, to: $0.query) }) {
                    return Double(DispatchTime.now().uptimeNanoseconds - asked.at) / 1e6
                }
            }
        }
        return nil
    }

    /// A matching, successful DNS response with an answer. SERVFAIL, truncation, wrong questions and
    /// empty answers do not establish that the resolver can answer KAIST names.
    static func isDNSAnswer(_ reply: [UInt8], to query: [UInt8]) -> Bool {
        guard query.count > 12, reply.count > query.count,
              reply[0...1] == query[0...1], reply[2] & 0xfa == 0x80, reply[3] & 0x0f == 0,
              reply[4] == 0, reply[5] == 1, reply[6] != 0 || reply[7] != 0 else { return false }
        return reply[12..<query.count] == query[12...]
    }

    private static func openSocket(_ type: Int32, interface: String?) -> Int32? {
        let socket = Darwin.socket(AF_INET, type, 0)
        guard socket >= 0 else { return nil }
        var enabled: Int32 = 1
        guard fcntl(socket, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            close(socket)
            return nil
        }
        if let interface {
            var index = if_nametoindex(interface)
            guard index != 0, setsockopt(socket, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size)) == 0 else {
                close(socket)
                return nil
            }
        }
        return socket
    }

    /// Nonblocking connect bounded by `timeout`. The socket is left blocking with the same bound for reads.
    private static func handshake(_ socket: Int32, _ address: sockaddr_in, port: UInt16, timeout: TimeInterval) -> Double? {
        var target = address
        target.sin_port = port.bigEndian
        let flags = fcntl(socket, F_GETFL)
        guard flags >= 0, fcntl(socket, F_SETFL, flags | O_NONBLOCK) == 0 else { return nil }
        let start = DispatchTime.now()
        let result = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 || errno == EINPROGRESS else { return nil }
        var descriptor = pollfd(fd: socket, events: Int16(POLLOUT), revents: 0)
        guard poll(&descriptor, 1, Int32(timeout * 1000)) == 1 else { return nil }
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(socket, SOL_SOCKET, SO_ERROR, &error, &length) == 0, error == 0 else { return nil }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
        guard fcntl(socket, F_SETFL, flags) == 0 else { return nil }
        var bound = timeval(tv_sec: Int(timeout), tv_usec: 0)
        guard setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &bound, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &bound, socklen_t(MemoryLayout<timeval>.size)) == 0 else { return nil }
        return elapsed
    }
}

/// Only the two comparison workers write these slots. The lock also protects the final read.
private final class RouteMeasurements: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double?] = [nil, nil]

    func set(_ value: Double?, at index: Int) { lock.withLock { values[index] = value } }
    var pair: (Double?, Double?) { lock.withLock { (values[0], values[1]) } }
}
