// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AIUsage",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "AIUsageCore"),
        .executableTarget(name: "AIUsage", dependencies: ["AIUsageCore"]),
        .testTarget(name: "AIUsageCoreTests", dependencies: ["AIUsageCore"]),
    ]
)
