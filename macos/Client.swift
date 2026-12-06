// The auto-kvpn command. Agents and scripts use the same controller as the menu, through the app's socket.
// It takes no password or code: account settings and verification codes belong to the menu app.
import Foundation

let usage = """
    Usage: auto-kvpn connect | disconnect | status [--json] | activity | --version

      connect      Connect, and renew the connection until disconnect. Starts the menu app if needed.
      disconnect   Disconnect and stop renewing.
      status       One sentence on the connection. With --json: the state, the path to KAIST, the tunnel
                   and its measurements, for scripts and agents.
      activity     The app's recent state changes, oldest first.
    """

@main
struct ClientMain {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--version"] { print("auto-kvpn \(applicationVersion)"); return }
        if arguments.isEmpty || arguments == ["--help"] { print(usage); return }
        guard let operation = arguments.first, ["connect", "disconnect", "status", "activity"].contains(operation),
              arguments.count == 1 || arguments == ["status", "--json"] else {
            fputs("Unsupported command. Run auto-kvpn --help.\n", stderr); exit(2)
        }
        do {
            if ["connect", "disconnect"].contains(operation), (try? request(appSocket, ["operation": "status"])) == nil {
                // The app hands itself over to its login item, so launchd keeps it running from here on.
                let launch = ["-g", "/Applications/AutoKVPN.app"] + (operation == "disconnect" ? ["--args", "--disconnect"] : [])
                guard try execute("/usr/bin/open", launch).0 == 0 else {
                    throw KVPNError.message("Auto KVPN could not be opened. Check that it is installed in Applications.")
                }
                let deadline = Date().addingTimeInterval(10)
                repeat {
                    if (try? request(appSocket, ["operation": "status"])) != nil { break }
                    Thread.sleep(forTimeInterval: 0.2)
                } while Date() < deadline
            }
            let response = try request(appSocket, ["operation": operation])
            if let error = response["error"] as? String { fputs("\(error)\n", stderr); exit(1) }
            if arguments.contains("--json") {
                let data = try JSONSerialization.data(withJSONObject: response, options: [.prettyPrinted, .sortedKeys])
                print(String(decoding: data, as: UTF8.self))
            } else if operation == "activity" {
                for line in response["activity"] as? [String] ?? [] { print(line) }
            } else {
                print(response["message"] as? String ?? "Request accepted.")
            }
        } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
    }
}
