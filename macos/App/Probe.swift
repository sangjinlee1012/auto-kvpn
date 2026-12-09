// The small bounded network probes Auto KVPN measures with, by BSD sockets: a name lookup, a TCP handshake, Apple's
// captive-portal check and a DNS question through one interface. Each returns its time or the `ProbeFailure` that
// says why it has none. The path check (PathCheck.swift), the routine KAIST check and a route comparison use them.
import Foundation
import Darwin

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
    /// The system resolver gave no address for the name. `code` is getaddrinfo's.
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

/// An address family of the physical network. The tunnel and KAIST's DNS are IPv4, but the network the Mac is on
/// may reach the internet over IPv6 only, such as a phone hotspot with NAT64.
enum AddressFamily: Equatable {
    case ipv4, ipv6
}

/// One address a probe can connect to, in either family, as getaddrinfo(3) returned it.
struct ProbeAddress {
    let family: AddressFamily
    /// A sockaddr_in or sockaddr_in6, with its length.
    fileprivate var storage: sockaddr_storage
    fileprivate let length: socklen_t

    /// Nil for any family but IPv4 and IPv6.
    init?(_ address: UnsafePointer<sockaddr>, length: socklen_t) {
        switch Int32(address.pointee.sa_family) {
        case AF_INET where length >= socklen_t(MemoryLayout<sockaddr_in>.size): family = .ipv4
        case AF_INET6 where length >= socklen_t(MemoryLayout<sockaddr_in6>.size): family = .ipv6
        default: return nil
        }
        storage = sockaddr_storage()
        self.length = family == .ipv4 ? socklen_t(MemoryLayout<sockaddr_in>.size) : socklen_t(MemoryLayout<sockaddr_in6>.size)
        withUnsafeMutableBytes(of: &storage) { target in
            target.copyMemory(from: UnsafeRawBufferPointer(start: address, count: Int(self.length)))
        }
    }

    /// The address with `port`, in network byte order where the family keeps it.
    fileprivate func with(port: UInt16) -> ProbeAddress {
        var copy = self
        withUnsafeMutableBytes(of: &copy.storage) { bytes in
            // sin_port and sin6_port both follow the length and family bytes.
            bytes.storeBytes(of: port.bigEndian, toByteOffset: 2, as: UInt16.self)
        }
        return copy
    }
}

/// Small bounded network probes with BSD sockets. The path checks resolve and connect in both families, because
/// the network may offer only one. KAIST's DNS question is IPv4, like the tunnel. Each returns its time or the
/// `ProbeFailure` that says why it has none.
enum Probe {
    enum CaptiveResult: Equatable { case success(Double), portal, failed(ProbeFailure) }
    // getaddrinfo cannot be cancelled. Limit abandoned resolver calls if the system resolver hangs.
    private static let resolverSlots = DispatchSemaphore(value: 2)
    /// How long the preferred family's connection attempt runs alone before the other family's starts, as in
    /// Happy Eyeballs (RFC 8305, section 5, which recommends 250 ms). Both then share the rest of the budget.
    static let attemptDelay: TimeInterval = 0.25

    /// The system resolver's addresses for `host` in both families, in its order, never empty, abandoned after
    /// `timeout` seconds. On a network with NAT64 and DNS64 the resolver gives IPv6 addresses for names that have
    /// only IPv4 ones. A resolver that hangs finishes on its own thread later. The thread is its own from the start,
    /// because a shared queue waits while other busy threads fill every CPU, and that wait would count against
    /// `timeout`.
    static func resolve(_ host: String, timeout: TimeInterval) -> Result<[ProbeAddress], ProbeFailure> {
        guard resolverSlots.wait(timeout: .now()) == .success else { return .failure(.resolverBusy) }
        final class Answer: @unchecked Sendable { var result: Result<[ProbeAddress], ProbeFailure> = .failure(.resolverBusy) }
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            defer { resolverSlots.signal() }
            var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                                 ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
            var list: UnsafeMutablePointer<addrinfo>?
            let code = getaddrinfo(host, nil, &hints, &list)
            if code == 0 {
                var found: [ProbeAddress] = []
                var item = list
                while let current = item {
                    if let address = current.pointee.ai_addr, let usable = ProbeAddress(address, length: current.pointee.ai_addrlen) {
                        found.append(usable)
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

    /// The addresses a connection tries, in order: the first of the preferred family, then the first of the
    /// other, as Happy Eyeballs interleaves families (RFC 8305, section 4).
    static func attempts(_ addresses: [ProbeAddress], preferring family: AddressFamily) -> [ProbeAddress] {
        let other: AddressFamily = family == .ipv4 ? .ipv6 : .ipv4
        return [family, other].compactMap { wanted in addresses.first { $0.family == wanted } }
    }

    /// TCP handshake time in milliseconds to the first of `addresses` that answers. `interface` binds the socket,
    /// bypassing VPN routes.
    static func connect(_ addresses: [ProbeAddress], preferring family: AddressFamily, port: UInt16, interface: String?,
                        timeout: TimeInterval) -> ProbeOutcome {
        race(attempts(addresses, preferring: family), port: port, interface: interface, timeout: timeout).map { socket, time in
            close(socket)
            return time
        }
    }

    /// Apple's captive-portal check: a network that answers with anything but "Success" holds a sign-in page.
    /// `port` is HTTP's, 80. Tests name another.
    static func captiveCheck(_ addresses: [ProbeAddress], preferring family: AddressFamily, host: String, interface: String?,
                             timeout: TimeInterval, port: UInt16 = 80) -> CaptiveResult {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        let socket: Int32
        let time: Double
        switch race(attempts(addresses, preferring: family), port: port, interface: interface, timeout: timeout) {
        case .success(let connected): (socket, time) = connected
        case .failure(let failure): return .failed(failure)
        }
        defer { close(socket) }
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
    /// not isolated encryption cost. Failure on either path leaves the comparison unavailable. The endpoint is
    /// KAIST's IPv4 DNS server on both: on a network without its own IPv4 the direct side's packets go through
    /// macOS's translator (464XLAT), and where the network has none, the direct side fails with its reason.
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
        switch openSocket(SOCK_DGRAM, family: .ipv4, interface: interface) {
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

    /// A socket of `family`, bound to `interface` when one is named, so it leaves only through that interface.
    private static func openSocket(_ type: Int32, family: AddressFamily, interface: String?) -> Result<Int32, ProbeFailure> {
        let socket = Darwin.socket(family == .ipv4 ? AF_INET : AF_INET6, type, 0)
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
            let bound = family == .ipv4
                ? setsockopt(socket, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size))
                : setsockopt(socket, IPPROTO_IPV6, IPV6_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size))
            guard bound == 0 else {
                let error = errno
                close(socket)
                return .failure(.refused(.bind, errno: error))
            }
        }
        return .success(socket)
    }

    /// Open a nonblocking stream socket and start its handshake to `address` on `port`.
    private static func startHandshake(_ address: ProbeAddress, port: UInt16, interface: String?) -> Result<Int32, ProbeFailure> {
        openSocket(SOCK_STREAM, family: address.family, interface: interface).flatMap { socket in
            let flags = fcntl(socket, F_GETFL)
            guard flags >= 0, fcntl(socket, F_SETFL, flags | O_NONBLOCK) == 0 else {
                let error = errno
                close(socket)
                return .failure(.refused(.connect, errno: error))
            }
            var target = address.with(port: port)
            let result = withUnsafePointer(to: &target.storage) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(socket, $0, target.length) }
            }
            guard result == 0 || errno == EINPROGRESS else {
                let error = errno
                close(socket)
                return .failure(.refused(.connect, errno: error))
            }
            return .success(socket)
        }
    }

    /// Connect to `attempts` in order within `timeout` seconds, as Happy Eyeballs does (RFC 8305, section 5): each
    /// attempt starts `attemptDelay` after the one before, or at once when nothing else is still trying, earlier
    /// attempts keep running, and the first handshake to complete wins. Returns its socket, blocking again with
    /// `timeout` as its read and write bound, and its own handshake time in milliseconds. When none completes,
    /// the failure is the first attempt's, which is the family the network offers natively.
    private static func race(_ attempts: [ProbeAddress], port: UInt16, interface: String?, timeout: TimeInterval)
        -> Result<(Int32, Double), ProbeFailure> {
        struct Running {
            let socket: Int32
            let index: Int
            let started: UInt64
        }
        let end = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1e9)
        let delay = UInt64(attemptDelay * 1e9)
        var failures: [ProbeFailure?] = Array(repeating: nil, count: attempts.count)
        var running: [Running] = []
        defer { running.forEach { close($0.socket) } }
        var next = 0
        var nextStart: UInt64 = 0
        while true {
            while next < attempts.count && (DispatchTime.now().uptimeNanoseconds >= nextStart || running.isEmpty) {
                let index = next
                next += 1
                switch startHandshake(attempts[index], port: port, interface: interface) {
                case .success(let socket):
                    let now = DispatchTime.now().uptimeNanoseconds
                    running.append(Running(socket: socket, index: index, started: now))
                    nextStart = now + delay
                case .failure(let failure):
                    failures[index] = failure
                }
            }
            let now = DispatchTime.now().uptimeNanoseconds
            guard !running.isEmpty, now < end else { break }
            let wake = next < attempts.count ? min(end, nextStart) : end
            var descriptors = running.map { pollfd(fd: $0.socket, events: Int16(POLLOUT), revents: 0) }
            let ready = poll(&descriptors, nfds_t(descriptors.count), Int32(max(1, (wake > now ? wake - now : 0) / 1_000_000)))
            if ready < 0 {
                guard errno == EINTR else {
                    failures[running[0].index] = .refused(.wait, errno: errno)
                    break
                }
                continue
            }
            // From the end, so removing one leaves the positions of those not yet seen.
            for (position, descriptor) in descriptors.enumerated().reversed() where descriptor.revents != 0 {
                let attempt = running.remove(at: position)
                var error: Int32 = 0
                var length = socklen_t(MemoryLayout<Int32>.size)
                guard getsockopt(attempt.socket, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else {
                    failures[attempt.index] = .refused(.connect, errno: errno)
                    close(attempt.socket)
                    continue
                }
                guard error == 0 else {
                    failures[attempt.index] = .rejected(errno: error)
                    close(attempt.socket)
                    continue
                }
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - attempt.started) / 1e6
                return connected(attempt.socket, timeout: timeout).map { ($0, elapsed) }
            }
        }
        for attempt in running where failures[attempt.index] == nil { failures[attempt.index] = .noAnswer(seconds: timeout) }
        return .failure(failures.compactMap { $0 }.first ?? .noAnswer(seconds: timeout))
    }

    /// Make a connected socket blocking again, with `timeout` seconds as its read and write bound. Closes it on failure.
    private static func connected(_ socket: Int32, timeout: TimeInterval) -> Result<Int32, ProbeFailure> {
        var bound = timeval(tv_sec: Int(timeout), tv_usec: 0)
        let flags = fcntl(socket, F_GETFL)
        guard flags >= 0, fcntl(socket, F_SETFL, flags & ~O_NONBLOCK) == 0,
              setsockopt(socket, SOL_SOCKET, SO_RCVTIMEO, &bound, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &bound, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
            let error = errno
            close(socket)
            return .failure(.refused(.connect, errno: error))
        }
        return .success(socket)
    }
}

/// Only the two comparison workers write these slots. The lock also protects the final read.
private final class RouteMeasurements: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [ProbeOutcome] = [.failure(.noAnswer(seconds: 0)), .failure(.noAnswer(seconds: 0))]

    func set(_ value: ProbeOutcome, at index: Int) { lock.withLock { values[index] = value } }
    var pair: (ProbeOutcome, ProbeOutcome) { lock.withLock { (values[0], values[1]) } }
}
