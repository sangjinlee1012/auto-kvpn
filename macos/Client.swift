// Automation uses the same user-session controller as the menu. No password arguments.
import Foundation

@main
struct ClientMain {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--version"] { print("auto-kvpn \(applicationVersion)"); return }
        if arguments.isEmpty || arguments == ["--help"] {
            print("Usage: auto-kvpn connect | disconnect | status [--json] | logs | --version\nConnect keeps renewing until Disconnect. Account settings and verification codes are entered in the menu app.")
            return
        }
        guard let operation = arguments.first, ["connect", "disconnect", "status", "logs"].contains(operation),
              arguments.count == 1 || (arguments == ["status", "--json"]) else {
            fputs("Unsupported command. Run auto-kvpn --help.\n", stderr); exit(2)
        }
        do {
            if ["connect", "disconnect"].contains(operation), (try? request(appSocket, ["operation": "status"])) == nil {
                let launch = ["-g", "/Applications/AutoKVPN.app"] + (operation == "disconnect" ? ["--args", "--disconnect"] : [])
                try execute("/usr/bin/open", launch)
                for _ in 0..<25 {
                    if (try? request(appSocket, ["operation": "status"])) != nil { break }
                    Thread.sleep(forTimeInterval: 0.2)
                }
            }
            let response = try request(appSocket, ["operation": operation])
            if arguments.contains("--json") || operation == "logs" {
                let data = try JSONSerialization.data(withJSONObject: response, options: [.prettyPrinted, .sortedKeys])
                print(String(decoding: data, as: UTF8.self))
            } else { print(response["error"] as? String ?? response["message"] as? String ?? "Request accepted.") }
            if response["error"] != nil { exit(1) }
        } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
    }
}
