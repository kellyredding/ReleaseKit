// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReleaseKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ReleaseUpdate", targets: ["ReleaseUpdate"]),
    ],
    targets: [
        .target(name: "ReleaseUpdate"),
        .testTarget(name: "ReleaseUpdateTests", dependencies: ["ReleaseUpdate"]),
    ],
    swiftLanguageModes: [.v5]
)
