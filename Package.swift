// swift-tools-version: 6.0
// Swift Package Manager owns native test discovery. App packaging is in scripts/build.sh.
import PackageDescription

let package = Package(
    name: "AutoKVPN",
    platforms: [.macOS(.v13)],
    products: [],
    targets: [
        // Every source under macos/ is tested, so a new file needs no entry here. Only the three entry points
        // (each has its own @main), the resources the build copies and the view renderer are left out.
        .target(name: "KVPNCore", path: "macos",
                exclude: ["README.md", "App/MenuApp.swift", "App/AppIcon.icns", "Client/Client.swift",
                          "Helper/HelperMain.swift", "Helper/Transport.sb", "RenderViews"]),
        // The developer tool that draws the app's views to PNG files (scripts/render-views.sh). Built with the
        // tests, so it keeps compiling as the views change.
        .executableTarget(name: "RenderViews", dependencies: ["KVPNCore"], path: "macos/RenderViews"),
        .testTarget(name: "KVPNTests", dependencies: ["KVPNCore"], path: "tests", exclude: ["README.md", "__pycache__", "support.py", "test_gateway.py", "test_sms.py", "test_runtime.py", "test_auth_worker.py", "test_install.py"])
    ],
    swiftLanguageModes: [.v5]
)
