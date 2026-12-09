// Validate bounded session cookies, addresses and tunnel identifiers before privileged operations.
import Foundation
import Darwin

/// A session cookie of 8 to 2048 printable ASCII characters without a semicolon, so it cannot add a header field.
func validCookie(_ value: String) -> Bool {
    guard (8...2048).contains(value.utf8.count) else { return false }
    return value.utf8.allSatisfy { (33...126).contains($0) && $0 != 59 }
}

/// A dotted IPv4 address of four decimal numbers from 0 to 255.
func validIPv4(_ value: String) -> Bool {
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    return parts.count == 4 && parts.allSatisfy {
        !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } && Int($0).map { (0...255).contains($0) } == true
    }
}

/// The 32-bit number of a dotted IPv4 address, such as 0xc0000002 for 192.0.0.2, or nil when `validIPv4` refuses it.
func ipv4Number(_ value: String) -> UInt32? {
    guard validIPv4(value) else { return nil }
    return value.split(separator: ".").reduce(UInt32(0)) { ($0 << 8) | UInt32($1)! }
}

/// The canonical text of an IPv6 address that a host on the internet can have, such as "64:ff9b::8ff8:75a5", or
/// nil. The text may hold only hexadecimal digits, colons and the dots of an embedded IPv4 part, so a zone index
/// ("%en0"), brackets or any other text is refused, and inet_pton(3) must accept it whole. Addresses that cannot
/// name a server on the internet are refused too: the unspecified and loopback addresses, link-local addresses
/// (fe80::/10, which need a zone index), multicast (ff00::/8), and IPv4-mapped (::ffff:0:0/96) and
/// IPv4-compatible (::/96) addresses, which stand for an IPv4 address. The result is inet_ntop(3)'s form,
/// lowercase and shortened, so one address has one text.
func canonicalIPv6(_ value: String) -> String? {
    // INET6_ADDRSTRLEN, 46, counts the terminating zero. The longest text, with an embedded IPv4 part, has 45.
    // macOS's inet_pton(3) also takes a group of more than four digits with leading zeros, such as "00064", which
    // RFC 4291 does not allow, so each group's length is checked here.
    guard (2...45).contains(value.utf8.count), value.utf8.allSatisfy({
        (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) || $0 == 58 || $0 == 46
    }), value.split(separator: ":").allSatisfy({ $0.contains(".") || $0.utf8.count <= 4 }) else { return nil }
    var address = in6_addr()
    guard inet_pton(AF_INET6, value, &address) == 1 else { return nil }
    let bytes = withUnsafeBytes(of: address) { Array($0) }
    let linkLocal = bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80
    let multicast = bytes[0] == 0xff
    let firstTenZero = bytes[0..<10].allSatisfy { $0 == 0 }
    let mapped = firstTenZero && bytes[10] == 0xff && bytes[11] == 0xff
    // Also covers the unspecified address :: and the loopback address ::1.
    let compatible = firstTenZero && bytes[10] == 0 && bytes[11] == 0
    guard !linkLocal, !multicast, !mapped, !compatible else { return nil }
    var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
    guard inet_ntop(AF_INET6, &address, &text, socklen_t(text.count)) != nil else { return nil }
    return String(cString: text)
}

/// A tunnel interface name, utun and a number.
func validTunnel(_ value: String) -> Bool {
    value.hasPrefix("utun") && (5...15).contains(value.utf8.count) && value.dropFirst(4).utf8.allSatisfy { (48...57).contains($0) }
}

/// A DNS name of letters, digits and hyphens, such as kaist.ac.kr.
func validDomain(_ value: String) -> Bool {
    let labels = value.split(separator: ".", omittingEmptySubsequences: false)
    return (1...253).contains(value.utf8.count) && labels.allSatisfy { label in
        (1...63).contains(label.utf8.count) && label.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
        }
    }
}
