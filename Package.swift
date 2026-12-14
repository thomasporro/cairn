// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SourceGitMac",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "GitCore"),
        .executableTarget(name: "SourceGitMac", dependencies: ["GitCore"]),
        .testTarget(name: "GitCoreTests", dependencies: ["GitCore"]),
    ]
)
