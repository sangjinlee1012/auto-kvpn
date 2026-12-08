// macOS effects behind the network transaction. Tests substitute this boundary without root access.
import Foundation
import SystemConfiguration

/// The macOS operations the network configuration performs. `SimulatedKernel` in the tests stands in for it.
protocol NetworkSystem {
    func run(_ path: String, _ arguments: [String]) throws -> (Int32, String)
    /// One snapshot of the IPv4 routing table.
    func routes() throws -> [RouteEntry]
    /// Use `servers` for names in `domains`, or for every name when `domains` is empty.
    func setDNS(_ servers: [String], domains: [String]) throws
    func removeDNS() throws
    func loadRoutes() throws -> [[String: String]]
    func saveRoutes(_ routes: [[String: String]]) throws
}

/// The real operations: route(8) and ifconfig(8), the routing table, the dynamic store's DNS and the journal file.
final class MacNetworkSystem: NetworkSystem {
    private let store = SCDynamicStoreCreate(nil, "Auto KVPN" as CFString, nil, nil)
    private let dnsKey = "State:/Network/Service/local.auto-kvpn/DNS" as CFString
    private let journal: String

    init(journal: String = "/var/run/auto-kvpn-helper/routes.json") { self.journal = journal }

    func run(_ path: String, _ arguments: [String]) throws -> (Int32, String) { try execute(path, arguments) }

    func routes() throws -> [RouteEntry] { try RoutingTable.read() }

    func setDNS(_ servers: [String], domains: [String]) throws {
        // A supplemental resolver: the empty domain matches every name.
        let matches = domains.isEmpty ? [""] : domains
        let dns: [String: Any] = ["ServerAddresses": servers, "SupplementalMatchDomains": matches,
            "SupplementalMatchOrders": Array(repeating: 100_000, count: matches.count), "SupplementalMatchDomainsNoSearch": 1]
        guard let store, SCDynamicStoreAddTemporaryValue(store, dnsKey, dns as CFDictionary) else {
            throw NetworkFailure.dnsUnavailable
        }
    }

    func removeDNS() throws {
        guard let store else { throw NetworkFailure.cleanupPending }
        if SCDynamicStoreRemoveValue(store, dnsKey) { return }
        // Removing an absent value is already complete. Other failures leave its state unknown.
        guard SCError() == kSCStatusNoKey else { throw NetworkFailure.cleanupPending }
    }

    func loadRoutes() throws -> [[String: String]] {
        let data: Data
        do {
            let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: journal))
            defer { try? file.close() }
            data = try file.read(upToCount: 262_145) ?? Data()
        }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile { return [] }
        catch { throw NetworkFailure.journalUnavailable }
        guard data.count <= 262_144,
              let saved = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] else {
            throw NetworkFailure.ownershipUnreadable
        }
        return saved
    }

    func saveRoutes(_ routes: [[String: String]]) throws {
        let data = try JSONSerialization.data(withJSONObject: routes)
        try data.write(to: URL(fileURLWithPath: journal), options: .atomic)
        guard chmod(journal, 0o600) == 0 else { throw NetworkFailure.journalUnavailable }
    }
}
