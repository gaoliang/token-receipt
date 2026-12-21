// swift-tools-version: 5.9

import Foundation
import PackageDescription

// Standalone Apple command line tools sometimes omit the testing plug-in on incremental builds.
let testingPlugin =
    "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
let testFlags: [SwiftSetting] =
    FileManager.default.fileExists(atPath: testingPlugin)
        && ProcessInfo.processInfo.environment["DEVELOPER_DIR"] == nil
    ? [.unsafeFlags(["-Xfrontend", "-load-plugin-library", "-Xfrontend", testingPlugin])] : []
let package = Package(
    name: "TokenReceipt",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "TokenReceipt", targets: ["TokenReceipt"])],
    targets: [
        .target(name: "Thermal", cSettings: [.unsafeFlags(["-O3"])]),
        .target(name: "Localizations"),
        .target(name: "ReceiptCore", dependencies: ["Thermal", "Localizations"]),
        .target(name: "ReleaseKit", dependencies: ["Localizations"]),
        .executableTarget(
            name: "TokenReceipt", dependencies: ["ReceiptCore", "Thermal", "ReleaseKit"],
            resources: [.copy("Assets")]),
        .testTarget(
            name: "ReceiptCoreTests", dependencies: ["ReceiptCore", "Thermal", "ReleaseKit"],
            swiftSettings: testFlags),
    ]
)
