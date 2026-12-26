// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AudioControl",
    platforms: [.macOS("15.0")],
    targets: [
        .executableTarget(name: "AudioControl"),
        .testTarget(name: "AudioControlTests", dependencies: ["AudioControl"]),
    ]
)
