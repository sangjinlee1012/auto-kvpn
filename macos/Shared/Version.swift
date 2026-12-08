// The bundle metadata is the runtime version authority. The build writes the product version, derived from the git
// tag, such as 0.4.0 or 0.4.0+3.g1a2b3c4, into CFBundleShortVersionString. App and helper of one build compare equal.
import Foundation

/// This build's version from its bundle's `CFBundleShortVersionString`, or "development" outside a bundle.
let applicationVersion: String = {
    // The command is usually started through the ~/.local/bin link by bare name, so argv[0] is not a path.
    guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return "development" }
    let directory = executable.deletingLastPathComponent()
    for metadata in [directory.deletingLastPathComponent().appendingPathComponent("Info.plist"),
                     directory.appendingPathComponent("Info.plist")] {
        if let data = try? Data(contentsOf: metadata),
           let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let version = value["CFBundleShortVersionString"] as? String { return version }
    }
    return "development"
}()

/// The helper payload records the exact copied OpenConnect build. Read once without starting a process.
let installedRuntimeVersion: String = {
    guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath(),
          let text = try? String(contentsOf: executable.deletingLastPathComponent().appendingPathComponent("runtime-version.txt"),
                                 encoding: .utf8) else { return "unknown" }
    return text.split(separator: "\n").first.map(String.init) ?? "unknown"
}()
