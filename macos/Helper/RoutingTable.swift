// The kernel's IPv4 routing table, read in one system call. The helper decides and verifies its
// routes against one such snapshot instead of asking route(8) about each route in turn.
import Foundation
import Darwin

/// Canonical IPv4 destination and mask, so a more-specific route cannot impersonate a recorded route.
struct IPv4Network: Equatable, Hashable {
    let address: UInt32
    let mask: UInt32

    /// `address` must be a valid dotted IPv4 address and `length` must be 0 to 32.
    init(address: String, length: Int) {
        self.init(address: Self.number(address)!, mask: length == 0 ? 0 : UInt32.max << (32 - length))
    }

    init(address: UInt32, mask: UInt32) {
        self.address = address & mask
        self.mask = mask
    }

    static func number(_ text: String) -> UInt32? {
        guard validIPv4(text) else { return nil }
        return text.split(separator: ".").reduce(UInt32(0)) { ($0 << 8) | UInt32($1)! }
    }

    static func text(_ number: UInt32) -> String {
        [24, 16, 8, 0].map { String((number >> $0) & 255) }.joined(separator: ".")
    }

    var length: Int { mask.nonzeroBitCount }

    func contains(_ number: UInt32) -> Bool { number & mask == address }

    var description: String { "\(Self.text(address))/\(length)" }
}

/// One usable IPv4 route as the kernel holds it.
struct RouteEntry: Equatable {
    let network: IPv4Network
    /// The next router, or nil when the route leads straight onto the interface's link.
    let gateway: String?
    let interface: String
    /// A per-destination copy the kernel made from a broader route. It is a cache, not a route anyone
    /// installed, and the kernel drops it when a covering route is added.
    let cloned: Bool
    /// Bound to one interface. Only traffic that names that interface uses it.
    let scoped: Bool

    /// A route someone installed for all traffic, as opposed to a clone or an interface-bound route.
    var installed: Bool { !cloned && !scoped }
}

/// Reads the kernel's IPv4 routing table and finds the route ordinary traffic to an address follows.
enum RoutingTable {
    /// Read every IPv4 route in one sysctl call. Reading needs no privilege.
    static func read() throws -> [RouteEntry] {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_DUMP, 0]
        // The table can grow between the size query and the read. Retry a few times with headroom.
        for _ in 0..<4 {
            var size = 0
            guard sysctl(&mib, 6, nil, &size, nil, 0) == 0 else { throw NetworkFailure.routeObservationFailed }
            size += size / 4 + 1024
            var bytes = [UInt8](repeating: 0, count: size)
            if sysctl(&mib, 6, &bytes, &size, nil, 0) == 0 {
                return try parse(Array(bytes.prefix(size))) { index in
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    return if_indextoname(UInt32(index), &name).map { String(cString: $0) }
                }
            }
            guard errno == ENOMEM else { throw NetworkFailure.routeObservationFailed }
        }
        throw NetworkFailure.routeObservationFailed
    }

    /// Decode NET_RT_DUMP messages: an rt_msghdr followed by the socket addresses named in rtm_addrs,
    /// each padded to four bytes. A malformed message makes the whole snapshot unusable.
    static func parse(_ bytes: [UInt8], interfaceName: (UInt16) -> String?) throws -> [RouteEntry] {
        let header = MemoryLayout<rt_msghdr>.size
        var entries: [RouteEntry] = []
        var offset = 0
        while offset < bytes.count {
            guard bytes.count - offset >= header else { throw NetworkFailure.routeObservationFailed }
            let message = bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: rt_msghdr.self) }
            let length = Int(message.rtm_msglen)
            guard length >= header, offset + length <= bytes.count else { throw NetworkFailure.routeObservationFailed }
            defer { offset += length }
            guard Int32(message.rtm_version) == RTM_VERSION else { throw NetworkFailure.routeObservationFailed }
            let flags = message.rtm_flags
            guard flags & RTF_UP != 0 else { continue }
            var addresses: [Int32: ArraySlice<UInt8>] = [:]
            var cursor = offset + header
            for slot in 0..<RTAX_MAX where message.rtm_addrs & (1 << slot) != 0 {
                guard cursor < offset + length else { throw NetworkFailure.routeObservationFailed }
                let size = Int(bytes[cursor])
                let padded = size == 0 ? 4 : 1 + ((size - 1) | 3)
                guard cursor + max(size, 1) <= offset + length else { throw NetworkFailure.routeObservationFailed }
                addresses[slot] = bytes[cursor..<cursor + size]
                cursor += padded
            }
            guard let destination = addresses[RTAX_DST], destination.count >= 8,
                  destination[destination.startIndex + 1] == UInt8(AF_INET),
                  let interface = interfaceName(message.rtm_index) else { continue }
            let host = flags & RTF_HOST != 0
            let mask: UInt32
            if host { mask = UInt32.max }
            else if let bits = addresses[RTAX_NETMASK] { mask = Self.inetBytes(bits) }
            else { mask = UInt32.max }
            var gateway: String?
            if let address = addresses[RTAX_GATEWAY], address.count >= 8, address[address.startIndex + 1] == UInt8(AF_INET) {
                gateway = IPv4Network.text(Self.inetBytes(address))
            }
            entries.append(RouteEntry(network: IPv4Network(address: Self.inetBytes(destination), mask: mask),
                                      gateway: gateway, interface: interface,
                                      cloned: flags & RTF_WASCLONED != 0, scoped: flags & RTF_IFSCOPE != 0))
        }
        return entries
    }

    /// The four address bytes of a sockaddr_in. A netmask may be truncated after its last nonzero byte,
    /// and a zero-length netmask is the default route's mask.
    private static func inetBytes(_ address: ArraySlice<UInt8>) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { value, index in
            let position = address.startIndex + 4 + index
            return (value << 8) | UInt32(position < address.endIndex ? address[position] : 0)
        }
    }

    /// The installed route that ordinary traffic to `address` follows: the longest matching prefix.
    /// Clones copy a broader route and scoped routes serve only interface-bound traffic, so neither decides.
    static func route(to address: UInt32, in table: [RouteEntry]) -> RouteEntry? {
        table.filter { $0.installed && $0.network.contains(address) }.max { $0.network.length < $1.network.length }
    }
}
