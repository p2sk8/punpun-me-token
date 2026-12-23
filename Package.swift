// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PunpunMeToken",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "PunpunMeTokenCore"),
        .executableTarget(name: "PunpunMeToken", dependencies: ["PunpunMeTokenCore"]),
        .testTarget(name: "PunpunMeTokenCoreTests", dependencies: ["PunpunMeTokenCore"]),
    ]
)
