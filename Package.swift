// swift-tools-version: 6.0
import Foundation
import PackageDescription

// An app vendors this file and Sources/ alone (bin/vendor). MEASURED (Swift
// 6.4.4): a test target without its folder fails the whole package's build.
let specs: [Target] = FileManager.default.fileExists(atPath: Context.packageDirectory + "/Tests/ReleaseUpdateTests")
    ? [.testTarget(name: "ReleaseUpdateTests", dependencies: ["ReleaseUpdate", "TestGuard"]),
       .testTarget(name: "ReleaseForwardTests", dependencies: ["ReleaseForward", "TestGuard"]),
       .testTarget(name: "ReleaseToolsTests", dependencies: ["ReleaseTools", "releasekit", "TestGuard"]),
       // The sandbox every test is in, and the C that enters it as their bundle is loaded.
       .target(name: "TestGuard", dependencies: ["ReleaseTools", "TestGuardStart"], path: "Tests/TestGuard"),
       .target(name: "TestGuardStart", path: "Tests/TestGuardStart")]
    : []

let package = Package(
    name: "ReleaseKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ReleaseUpdate", targets: ["ReleaseUpdate"]),
        .library(name: "ReleaseForward", targets: ["ReleaseForward"]),
        .executable(name: "releasekit-update", targets: ["releasekit-update"]),
        .executable(name: "releasekit", targets: ["releasekit"]),
    ],
    targets: [
        .target(name: "ReleaseUpdate"),
        // Linked into an app's own program, so it depends on nothing, ReleaseUpdate least of all.
        .target(name: "ReleaseForward"),
        .executableTarget(name: "releasekit-update", dependencies: ["ReleaseUpdate"]),
        // What the kit's scripts decide, a subcommand each, started by scripts/program.sh. Never shipped.
        .target(name: "ReleaseTools", dependencies: ["ReleaseSandbox"]),
        .target(name: "ReleaseSandbox"),
        .executableTarget(name: "releasekit", dependencies: ["ReleaseTools"]),
    ] + specs,
    swiftLanguageModes: [.v5]
)
