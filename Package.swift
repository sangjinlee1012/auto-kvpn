// swift-tools-version: 6.0
// Swift Package Manager owns native test discovery. App packaging is in scripts/build.sh.
import PackageDescription

let package = Package(
    name: "AutoKVPN",
    platforms: [.macOS(.v13)],
    products: [],
    targets: [
        .target(name: "KVPNCore", path: "macos", exclude: ["Transport.sb", "AppIcon.icns", "MenuApp.swift", "Client.swift", "HelperMain.swift", "SettingsWindow.swift", "ActivityView.swift"],
                sources: ["IPC.swift", "Recovery.swift", "Validation.swift", "SystemNetwork.swift", "NetworkConfiguration.swift", "Helper.swift", "Authentication.swift", "Credentials.swift", "SessionLogout.swift", "PathCheck.swift", "Statistics.swift", "Controller.swift", "Notifications.swift", "Setup.swift", "Version.swift", "StatusCard.swift", "StatusDetails.swift", "StatusPopover.swift", "DisplayPreferences.swift", "ConnectionHistory.swift", "ConnectionActivity.swift", "ActivityStore.swift"]),
        .testTarget(name: "KVPNTests", dependencies: ["KVPNCore"], path: "tests", exclude: ["__pycache__", "support.py", "test_gateway.py", "test_sms.py", "test_runtime.py", "test_auth_worker.py", "test_install.py"], sources: ["NativeTests.swift", "ControllerTests.swift", "NotificationTests.swift", "PathTests.swift", "SetupTests.swift", "SettingsTests.swift", "KeychainTests.swift", "LogoutTests.swift", "StatisticsTests.swift", "PopoverTests.swift", "ActivityTests.swift"])
    ],
    swiftLanguageModes: [.v5]
)
