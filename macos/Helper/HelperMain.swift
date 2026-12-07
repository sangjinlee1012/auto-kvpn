// Installed root service entry point and fixed OpenConnect network-hook adapter.
import Foundation
import Darwin

@main
struct HelperMain {
    static func main() {
        guard geteuid() == 0 else { fputs("AutoKVPNHelper requires its installed system service.\n", stderr); exit(1) }
        // Installer readiness check. It reads status only and requires the installed matching payload.
        if CommandLine.arguments == [CommandLine.arguments[0], "--check"] {
            guard let status = askHelper(.status).status, status.build.version == applicationVersion,
                  status.network == .clean else { exit(1) }
            return
        }
        // Installer step before this helper is replaced: keep the working session for the next helper.
        if CommandLine.arguments == [CommandLine.arguments[0], "--hand-over"] {
            guard askHelper(.handOver, timeout: 15).status != nil else { exit(1) }
            return
        }
        if CommandLine.arguments == [CommandLine.arguments[0], "--network-hook"] {
            let environment = ProcessInfo.processInfo.environment
            let allowed = environment.filter { key, _ in
                ["reason", "VPNPID", "VPNGATEWAY", "TUNDEV", "CISCO_DEF_DOMAIN"].contains(key) ||
                    key.hasPrefix("INTERNAL_IP") || key.hasPrefix("CISCO_SPLIT")
            }
            // OpenConnect waits for this hook. Installing many routes on a loaded Mac can take seconds.
            switch askHelper(.networkHook(allowed), timeout: 60) {
            case .status: return
            case .refused, .incompatible: fputs("KVPN network configuration failed.\n", stderr); exit(1)
            case .unanswered: fputs("KVPN network helper unavailable.\n", stderr); exit(1)
            }
        }
        guard CommandLine.arguments.count == 1 else { exit(1) }
        do {
            let value = try String(contentsOfFile: helperRoot + "/allowed-uid", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let owner = uid_t(value), owner >= 501 else { throw KVPNError.message("Invalid installed owner.") }
            let helper = Helper(log: TransportLog(), handoff: SessionHandoff())
            let server = LocalServer()
            try server.start(path: helperSocket, owner: owner, handler: helper.serve)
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
