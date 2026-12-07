// Installed root service entry point and fixed OpenConnect network-hook adapter.
import Foundation
import Darwin

@main
struct HelperMain {
    static func main() {
        guard geteuid() == 0 else { fputs("AutoKVPNHelper requires its installed system service.\n", stderr); exit(1) }
        // Installer readiness check. It reads status only and requires the installed matching payload.
        if CommandLine.arguments == [CommandLine.arguments[0], "--check"] {
            guard let result = try? request(helperSocket, ["operation": "status"]), isHelperStatus(result),
                  result["version"] as? String == applicationVersion,
                  result["network_error"] as? String == "" else { exit(1) }
            return
        }
        // Installer step before this helper is replaced: keep the working session for the next helper.
        if CommandLine.arguments == [CommandLine.arguments[0], "--hand-over"] {
            guard let result = try? request(helperSocket, ["operation": "handover"], timeout: 15), result["error"] == nil else { exit(1) }
            return
        }
        if CommandLine.arguments == [CommandLine.arguments[0], "--network-hook"] {
            let environment = ProcessInfo.processInfo.environment
            let allowed = environment.filter { key, _ in
                ["reason", "VPNPID", "VPNGATEWAY", "TUNDEV", "CISCO_DEF_DOMAIN"].contains(key) ||
                    key.hasPrefix("INTERNAL_IP") || key.hasPrefix("CISCO_SPLIT")
            }
            do {
                // OpenConnect waits for this hook. Installing many routes on a loaded Mac can take seconds.
                let result = try request(helperSocket, ["operation": "network", "values": allowed], timeout: 60)
                if result["error"] != nil { fputs("KVPN network configuration failed.\n", stderr); exit(1) }
            } catch { fputs("KVPN network helper unavailable.\n", stderr); exit(1) }
            return
        }
        guard CommandLine.arguments.count == 1 else { exit(1) }
        do {
            let value = try String(contentsOfFile: helperRoot + "/allowed-uid", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let owner = uid_t(value), owner >= 501 else { throw KVPNError.message("Invalid installed owner.") }
            let helper = Helper(log: TransportLog(), handoff: SessionHandoff())
            let server = LocalServer()
            try server.start(path: helperSocket, owner: owner, handler: helper.handle)
            signal(SIGTERM, SIG_IGN)
            signal(SIGINT, SIG_IGN)
            let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
            let interruption = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
            termination.setEventHandler { helper.shutdown() }
            interruption.setEventHandler { helper.shutdown() }
            termination.resume()
            interruption.resume()
            withExtendedLifetime((server, helper, termination, interruption)) { RunLoop.current.run() }
        } catch { fputs("KVPN helper failed to start. Check installation.\n", stderr); exit(1) }
    }
}
