// The bundle metadata, generated from VERSION, is the runtime version authority.
import Foundation

let applicationVersion: String = {
    let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let metadata = executable.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    guard let data = try? Data(contentsOf: metadata),
          let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          let version = value["CFBundleShortVersionString"] as? String else { return "development" }
    return version
}()
