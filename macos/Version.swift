// The bundle metadata, generated from VERSION, is the runtime version authority.
import Foundation

let applicationVersion: String = {
    // The command is usually started through the ~/.local/bin link by bare name, so argv[0] is not a path.
    guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return "development" }
    let metadata = executable.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    guard let data = try? Data(contentsOf: metadata),
          let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          let version = value["CFBundleShortVersionString"] as? String else { return "development" }
    return version
}()
