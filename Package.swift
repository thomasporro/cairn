// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SourceGitMac",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "GitCore"),
        .executableTarget(name: "SourceGitMac", dependencies: ["GitCore"]),
        .testTarget(name: "GitCoreTests", dependencies: ["GitCore"]),
    ]
)
