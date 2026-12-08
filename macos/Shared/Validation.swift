// Validate bounded session cookies and IPv4 tunnel identifiers before privileged operations.
import Foundation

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
