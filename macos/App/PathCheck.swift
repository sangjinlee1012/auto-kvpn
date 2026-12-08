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

enum InternetObservation: Equatable {
    case reachable(milliseconds: Double)
    /// The network answers web requests with its own page: a captive portal sign-in.
    case captivePortal
    case noDNSServer
    /// Names do not resolve, for this reason, while a known address may still answer.
    case dnsNotAnswering(ProbeFailure)
    case unreachable(ProbeFailure)
}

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

/// One probe's result: its time in milliseconds, or why it gave none.
typealias ProbeOutcome = Result<Double, ProbeFailure>

extension Result where Success == Double, Failure == ProbeFailure {
    /// The time in milliseconds, nil when the probe failed.
    var milliseconds: Double? { try? get() }

    var failure: ProbeFailure? {
        if case .failure(let failure) = self { return failure }
        return nil
    }
}

/// Why a probe gave no time. A closed set that every probe maps into, so the panel and the diagnostic messages
/// name the cause rather than "failed", and a cause that was not observed is not guessed (PRG-3). `errno` and
/// `code` are the system's own error numbers, which the sentence names in the system's words.
enum ProbeFailure: Error, Equatable {
    /// The interface the probe must use is missing, or is not the kind the check needs, such as a tunnel that
    /// has closed.
    case interfaceUnavailable(String)
    /// No usable server address to ask, such as a tunnel that offered no DNS server.
    case noServer
    /// The system resolver gave no IPv4 address for the name. `code` is getaddrinfo's.
    case nameNotResolved(code: Int32)
    /// Two earlier name lookups still hang, so no third is started.
    case resolverBusy
    /// macOS refused one step of the probe on this Mac, such as sending with no route to the host.
    case refused(SocketStep, errno: Int32)
    /// The network answered with an error instead of the destination's answer, such as port or host unreachable.
    case rejected(errno: Int32)
    /// Nothing usable arrived within this many seconds.
    case noAnswer(seconds: Double)
    /// Replies arrived, but none answered the question, such as a DNS failure code or an empty answer.
    case unusableAnswer

    /// One sentence naming the cause, such as "No answer from 143.248.1.177 through the tunnel within 5 s.".
    /// `destination` is what was asked and `route` names the way, such as "through the tunnel" or "over en0".
    func sentence(asking destination: String, route: String) -> String {
        switch self {
        case .interfaceUnavailable(let name):
            return "The interface \(name) is not available to ask \(destination)."
        case .noServer:
            return "There was no DNS server to ask \(route)."
        case .nameNotResolved(let code):
            return "\(destination) did not resolve \(route) (\(String(cString: gai_strerror(code))))."
        case .resolverBusy:
            return "macOS was still resolving earlier names, so \(destination) was not asked."
        case .refused(let step, let errno):
            return "macOS could not \(step.rawValue) to ask \(destination) \(route) (\(String(cString: strerror(errno))))."
        case .rejected(let errno):
            return "The network rejected the request to \(destination) \(route) (\(String(cString: strerror(errno))))."
        case .noAnswer(let seconds):
            return "No answer from \(destination) \(route) within \(Self.seconds(seconds))."
        case .unusableAnswer:
            return "\(destination) replied \(route), but not with an answer to the question."
        }
    }

    /// "5 s" or "2.5 s": a budget to a tenth of a second.
    private static func seconds(_ value: Double) -> String {
        let tenths = (value * 10).rounded()
        return tenths.truncatingRemainder(dividingBy: 10) == 0 ? "\(Int(tenths / 10)) s" : String(format: "%.1f s", tenths / 10)
    }
}

/// The step of a probe that macOS refused, as `ProbeFailure.refused` names it.
enum SocketStep: String, Equatable {
    case open = "open a socket"
    case bind = "bind a socket to its interface"
    case connect = "connect"
    case send = "send"
    case receive = "receive"
    case wait = "wait for a reply"
}

/// The one way Auto KVPN asks KAIST's DNS through the tunnel. The routine check (REC-4) and the tunnel side of a
/// route comparison (STA-9) both ask from it, so they cannot differ in which server they ask or how long they wait.
struct KAISTQuestion: Equatable {
    /// Seconds for one routine check over all its servers. Each server gets an even share of what is left, and
    /// each share sends three copies of the question, so one lost datagram does not fail a server. Five seconds
    /// ends a check well before the ten-second recheck (`KAISTProbe.recheck`).
    static let budget: TimeInterval = 5

    let interface: String
    /// The servers in the order asked: the one that answered the last check first, then the rest as the tunnel
    /// offered them. A server that went silent while another answers is then not asked first again.
    let servers: [String]

    init(network: TunnelNetwork, answeredBy: String?) {
        interface = network.interface
        if let answeredBy, network.dns.contains(answeredBy) {
            servers = [answeredBy] + network.dns.filter { $0 != answeredBy }
        } else {
            servers = network.dns
        }
    }

    /// What a comparison asks on both routes: the first server, for the share of the budget the routine check
    /// gives it. A comparison needs one server on both routes, so it cannot move on to the next server.
    var first: (server: String, seconds: TimeInterval)? {
        servers.first.map { ($0, Self.budget / Double(servers.count)) }
    }
}

/// One question to KAIST's DNS through the tunnel: the servers asked in turn, until one answers.
struct DNSCheck: Equatable {
    struct Attempt: Equatable {
        let server: String
        let outcome: ProbeOutcome
    }

    /// Each server asked, in order. Only the last can have answered. Empty when there was no server to ask.
    let attempts: [Attempt]

    /// The answering server's time in milliseconds, nil when none answered.
    var milliseconds: Double? { attempts.last?.outcome.milliseconds }

    /// The server that answered.
    var answeredBy: String? { milliseconds == nil ? nil : attempts.last?.server }

    /// Each server that gave no answer and why, one sentence each, for the diagnostic messages. Empty when the
    /// first server asked answered.
    var failures: [String] {
        guard !attempts.isEmpty else { return [ProbeFailure.noServer.sentence(asking: "KAIST", route: "through the tunnel")] }
        return attempts.compactMap { attempt in
            attempt.outcome.failure?.sentence(asking: attempt.server, route: "through the tunnel")
        }
    }
}

/// Small bounded network probes with BSD sockets. IPv4 only, like the tunnel. Each returns its time or the
/// `ProbeFailure` that says why it has none.
enum Probe {
    enum CaptiveResult: Equatable { case success(Double), portal, failed(ProbeFailure) }
    // getaddrinfo cannot be cancelled. Limit abandoned resolver calls if the system resolver hangs.
    private static let resolverSlots = DispatchSemaphore(value: 2)

    /// The system resolver's IPv4 addresses for `host`, never empty, abandoned after `timeout` seconds. A resolver
    /// that hangs finishes on its own thread later.
    static func resolve(_ host: String, timeout: TimeInterval) -> Result<[sockaddr_in], ProbeFailure> {
        guard resolverSlots.wait(timeout: .now()) == .success else { return .failure(.resolverBusy) }
        final class Answer: @unchecked Sendable { var result: Result<[sockaddr_in], ProbeFailure> = .failure(.resolverBusy) }
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            defer { resolverSlots.signal() }
            var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                                 ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
            var list: UnsafeMutablePointer<addrinfo>?
            let code = getaddrinfo(host, nil, &hints, &list)
            if code == 0 {
                var found: [sockaddr_in] = []
                var item = list
                while let current = item {
                    if let address = current.pointee.ai_addr, current.pointee.ai_family == AF_INET {
                        found.append(address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee })
                    }
                    item = current.pointee.ai_next
                }
                freeaddrinfo(list)
                answer.result = found.isEmpty ? .failure(.nameNotResolved(code: EAI_NONAME)) : .success(found)
            } else {
                answer.result = .failure(.nameNotResolved(code: code))
            }
            done.signal()
        }
        return done.wait(timeout: .now() + timeout) == .success ? answer.result : .failure(.noAnswer(seconds: timeout))
    }

    /// TCP handshake time in milliseconds. `interface` binds the socket, bypassing VPN routes.
    static func connect(_ address: sockaddr_in, port: UInt16, interface: String?, timeout: TimeInterval) -> ProbeOutcome {
        openSocket(SOCK_STREAM, interface: interface).flatMap { socket in
            defer { close(socket) }
            return handshake(socket, address, port: port, timeout: timeout)
        }
    }

    /// Apple's captive-portal check: a network that answers with anything but "Success" holds a sign-in page.
    static func captiveCheck(_ address: sockaddr_in, host: String, interface: String?, timeout: TimeInterval) -> CaptiveResult {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let socket: Int32
        switch openSocket(SOCK_STREAM, interface: interface) {
        case .success(let opened): socket = opened
        case .failure(let failure): return .failed(failure)
        }
        defer { close(socket) }
        let time: Double
        switch handshake(socket, address, port: 80, timeout: timeout) {
        case .success(let milliseconds): time = milliseconds
        case .failure(let failure): return .failed(failure)
        }
        let request = "GET /hotspot-detect.html HTTP/1.0\r\nHost: \(host)\r\nUser-Agent: CaptiveNetworkSupport\r\n\r\n"
        guard send(socket, request, request.utf8.count, 0) == request.utf8.count else { return .failed(.refused(.send, errno: errno)) }
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 2048)
        var receiveError: Int32?
        while response.count < 16_384 {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return .failed(.noAnswer(seconds: timeout)) }
            var bound = timeval(tv_sec: Int(remaining), tv_usec: Int32((remaining - floor(remaining)) * 1e6))
            guard setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &bound, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
                return .failed(.refused(.receive, errno: errno))
            }
            let count = recv(socket, &buffer, buffer.count, 0)
            if count < 0 { receiveError = errno }
            if count <= 0 { break }
            response.append(contentsOf: buffer.prefix(count))
        }
        guard !response.isEmpty else {
            // A receive timeout reports EAGAIN. Any other error is the network's answer, and a clean close with
            // nothing sent is a reply that answers nothing.
            switch receiveError {
            case nil: return .failed(.unusableAnswer)
            case EAGAIN?, EWOULDBLOCK?: return .failed(.noAnswer(seconds: timeout))
            case let error?: return .failed(.rejected(errno: error))
            }
        }
        let text = String(decoding: response, as: UTF8.self)
        return text.hasPrefix("HTTP/1.") && text.contains(" 200 ") && text.contains("<TITLE>Success</TITLE>")
            ? .success(time) : .portal
    }

    /// Try the offered resolvers through the actual utun interface within one total time budget.
    /// Binding prevents a working physical-network route from disguising a broken VPN route.
    static func dnsCheck(servers: [String], interface: String, timeout: TimeInterval) -> DNSCheck {
        guard validTunnel(interface) else {
            return DNSCheck(attempts: servers.map { .init(server: $0, outcome: .failure(.interfaceUnavailable(interface))) })
        }
        let end = ProcessInfo.processInfo.systemUptime + timeout
        var attempts: [DNSCheck.Attempt] = []
        for (index, server) in servers.enumerated() {
            let remaining = end - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { break }
            let share = remaining / Double(servers.count - index)
            let outcome = dnsRoundTrip(server: server, interface: interface, timeout: share)
            attempts.append(.init(server: server, outcome: outcome))
            if outcome.milliseconds != nil { break }
        }
        return DNSCheck(attempts: attempts)
    }

    /// Compare the same DNS request and endpoint on two interfaces. This measures route difference,
    /// not isolated encryption cost. Failure on either path leaves the comparison unavailable.
    static func compareRoutes(server: String, tunnel: String, physical: String, timeout: TimeInterval,
                              measure: @escaping @Sendable (String, String, TimeInterval) -> ProbeOutcome = { dnsRoundTrip(server: $0, interface: $1, timeout: $2) })
        -> (viaVPN: ProbeOutcome, direct: ProbeOutcome) {
        // A comparison needs both routes, so neither is measured when one cannot be.
        guard validIPv4(server) else { return (.failure(.noServer), .failure(.noServer)) }
        guard validTunnel(tunnel) else { return (.failure(.interfaceUnavailable(tunnel)), .failure(.interfaceUnavailable(tunnel))) }
        guard !validTunnel(physical), if_nametoindex(physical) != 0 else {
            return (.failure(.interfaceUnavailable(physical)), .failure(.interfaceUnavailable(physical)))
        }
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
                             attempts: Int = 3) -> ProbeOutcome {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard inet_pton(AF_INET, server, &address.sin_addr) == 1 else { return .failure(.noServer) }
        let socket: Int32
        switch openSocket(SOCK_DGRAM, interface: interface) {
        case .success(let opened): socket = opened
        case .failure(let failure): return .failure(failure)
        }
        defer { close(socket) }
        // A connected datagram socket only accepts replies from the requested server and port.
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return .failure(.refused(.connect, errno: errno)) }
        let start = DispatchTime.now().uptimeNanoseconds
        let interval = UInt64(timeout * 1e9) / UInt64(max(1, attempts))
        var sent: [(query: [UInt8], at: UInt64)] = []
        var reply = [UInt8](repeating: 0, count: 512)
        // What came back instead of an answer, so a check without one says why.
        var rejection: Int32?
        var unusable = false
        for attempt in 1...max(1, attempts) {
            let id = UInt16.random(in: 0...UInt16.max)
            var query: [UInt8] = [UInt8(id >> 8), UInt8(id & 0xff), 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]
            for label in ["kaist", "ac", "kr"] { query.append(UInt8(label.utf8.count)); query += Array(label.utf8) }
            query += [0, 0, 1, 0, 1]
            let sentAt = DispatchTime.now().uptimeNanoseconds
            guard send(socket, query, query.count, 0) == query.count else { return .failure(.refused(.send, errno: errno)) }
            sent.append((query, sentAt))
            let resend = start + interval * UInt64(attempt)
            while true {
                let now = DispatchTime.now().uptimeNanoseconds
                guard now < resend else { break }
                var descriptor = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
                let ready = poll(&descriptor, 1, max(1, Int32((resend - now) / 1_000_000)))
                guard ready >= 0 else { return .failure(.refused(.wait, errno: errno)) }
                guard ready == 1 else { break }
                // An ICMP error on the connected socket ends this copy, not the whole check.
                let count = recv(socket, &reply, reply.count, 0)
                guard count > 0 else {
                    if count < 0 { rejection = errno }
                    break
                }
                let answer = Array(reply.prefix(count))
                if let asked = sent.first(where: { isDNSAnswer(answer, to: $0.query) }) {
                    return .success(Double(DispatchTime.now().uptimeNanoseconds - asked.at) / 1e6)
                }
                unusable = true
            }
        }
        if unusable { return .failure(.unusableAnswer) }
        if let rejection { return .failure(.rejected(errno: rejection)) }
        return .failure(.noAnswer(seconds: timeout))
    }

    /// A matching, successful DNS response with an answer. SERVFAIL, truncation, wrong questions and
    /// empty answers do not establish that the resolver can answer KAIST names.
    static func isDNSAnswer(_ reply: [UInt8], to query: [UInt8]) -> Bool {
        guard query.count > 12, reply.count > query.count,
              reply[0...1] == query[0...1], reply[2] & 0xfa == 0x80, reply[3] & 0x0f == 0,
              reply[4] == 0, reply[5] == 1, reply[6] != 0 || reply[7] != 0 else { return false }
        return reply[12..<query.count] == query[12...]
    }

    private static func openSocket(_ type: Int32, interface: String?) -> Result<Int32, ProbeFailure> {
        let socket = Darwin.socket(AF_INET, type, 0)
        guard socket >= 0 else { return .failure(.refused(.open, errno: errno)) }
        var enabled: Int32 = 1
        guard fcntl(socket, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            let error = errno
            close(socket)
            return .failure(.refused(.open, errno: error))
        }
        if let interface {
            var index = if_nametoindex(interface)
            guard index != 0 else {
                close(socket)
                return .failure(.interfaceUnavailable(interface))
            }
            guard setsockopt(socket, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size)) == 0 else {
                let error = errno
                close(socket)
                return .failure(.refused(.bind, errno: error))
            }
        }
        return .success(socket)
    }

    /// Nonblocking connect bounded by `timeout` seconds. The socket is left blocking with the same bound for reads.
    private static func handshake(_ socket: Int32, _ address: sockaddr_in, port: UInt16, timeout: TimeInterval) -> ProbeOutcome {
        var target = address
        target.sin_port = port.bigEndian
        let flags = fcntl(socket, F_GETFL)
        guard flags >= 0, fcntl(socket, F_SETFL, flags | O_NONBLOCK) == 0 else { return .failure(.refused(.connect, errno: errno)) }
        let start = DispatchTime.now()
        let result = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 || errno == EINPROGRESS else { return .failure(.refused(.connect, errno: errno)) }
        var descriptor = pollfd(fd: socket, events: Int16(POLLOUT), revents: 0)
        let ready = poll(&descriptor, 1, Int32(timeout * 1000))
        guard ready >= 0 else { return .failure(.refused(.wait, errno: errno)) }
        guard ready == 1 else { return .failure(.noAnswer(seconds: timeout)) }
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(socket, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else { return .failure(.refused(.connect, errno: errno)) }
        guard error == 0 else { return .failure(.rejected(errno: error)) }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
        guard fcntl(socket, F_SETFL, flags) == 0 else { return .failure(.refused(.connect, errno: errno)) }
        var bound = timeval(tv_sec: Int(timeout), tv_usec: 0)
        guard setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &bound, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &bound, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
            return .failure(.refused(.connect, errno: errno))
        }
        return .success(elapsed)
    }
}

/// Only the two comparison workers write these slots. The lock also protects the final read.
private final class RouteMeasurements: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [ProbeOutcome] = [.failure(.noAnswer(seconds: 0)), .failure(.noAnswer(seconds: 0))]

    func set(_ value: ProbeOutcome, at index: Int) { lock.withLock { values[index] = value } }
    var pair: (ProbeOutcome, ProbeOutcome) { lock.withLock { (values[0], values[1]) } }
}
