// swift-tools-version: 6.0
import Foundation
import PackageDescription

// An app vendors this file and Sources/ alone (bin/vendor). MEASURED (Swift
// 6.4.4): a test target without its folder fails the whole package's build.
let specs: [Target] = FileManager.default.fileExists(atPath: Context.packageDirectory + "/Tests/ReleaseUpdateTests")
    ? [.testTarget(name: "ReleaseUpdateTests", dependencies: ["ReleaseUpdate"]),
       .testTarget(name: "ReleaseForwardTests", dependencies: ["ReleaseForward"])]
    : []

let package = Package(
    name: "ReleaseKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ReleaseUpdate", targets: ["ReleaseUpdate"]),
        .library(name: "ReleaseForward", targets: ["ReleaseForward"]),
        .executable(name: "releasekit-update", targets: ["releasekit-update"]),
    ],
    targets: [
        .target(name: "ReleaseUpdate"),
        // Linked into an app's own program, so it depends on nothing, ReleaseUpdate least of all.
        .target(name: "ReleaseForward"),
        .executableTarget(name: "releasekit-update", dependencies: ["ReleaseUpdate"]),
    ] + specs,
    swiftLanguageModes: [.v5]
)
