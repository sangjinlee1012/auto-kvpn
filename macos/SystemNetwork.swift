// macOS effects behind the network transaction. Tests substitute this boundary without root access.
import Foundation
import SystemConfiguration

protocol NetworkSystem {
    func run(_ path: String, _ arguments: [String]) throws -> (Int32, String)
    /// Use `servers` for names in `domains`, or for every name when `domains` is empty.
    func setDNS(_ servers: [String], domains: [String]) throws
    func removeDNS()
    func loadRoutes() -> [[String: String]]
    func saveRoutes(_ routes: [[String: String]]) throws
}

final class MacNetworkSystem: NetworkSystem {
    private let store = SCDynamicStoreCreate(nil, "Auto KVPN" as CFString, nil, nil)!
    private let dnsKey = "State:/Network/Service/local.auto-kvpn/DNS" as CFString
    private let journal = "/var/run/auto-kvpn-helper/routes.json"

    func run(_ path: String, _ arguments: [String]) throws -> (Int32, String) { try execute(path, arguments) }

    func setDNS(_ servers: [String], domains: [String]) throws {
        // A supplemental resolver: the empty domain matches every name.
        let matches = domains.isEmpty ? [""] : domains
        let dns: [String: Any] = ["ServerAddresses": servers, "SupplementalMatchDomains": matches,
            "SupplementalMatchOrders": Array(repeating: 100_000, count: matches.count), "SupplementalMatchDomainsNoSearch": 1]
        guard SCDynamicStoreAddTemporaryValue(store, dnsKey, dns as CFDictionary) else {
            throw KVPNError.message("Could not install temporary VPN DNS.")
        }
    }

    func removeDNS() { SCDynamicStoreRemoveValue(store, dnsKey) }

    func loadRoutes() -> [[String: String]] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: journal)),
              let saved = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] else { return [] }
        return saved
    }

    func saveRoutes(_ routes: [[String: String]]) throws {
        let data = try JSONSerialization.data(withJSONObject: routes)
        try data.write(to: URL(fileURLWithPath: journal), options: .atomic)
        chmod(journal, 0o600)
    }
}
