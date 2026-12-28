// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Kadeh",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "KadehCore"),
        .executableTarget(name: "Kadeh", dependencies: ["KadehCore"]),
        .testTarget(name: "KadehCoreTests", dependencies: ["KadehCore"]),
    ]
)
