// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CairnMac",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "GitCore"),
        .executableTarget(name: "CairnMac", dependencies: ["GitCore"]),
        .executableTarget(name: "cairn", dependencies: ["GitCore"]),
        .testTarget(name: "GitCoreTests", dependencies: ["GitCore"]),
    ]
)
