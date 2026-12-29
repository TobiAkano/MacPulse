// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacPulse",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MacPulse"),
        .testTarget(name: "MacPulseTests", dependencies: ["MacPulse"])
    ]
)
