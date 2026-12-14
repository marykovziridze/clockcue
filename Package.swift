// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ClockCue",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "ClockCueCore"),
        .executableTarget(name: "ClockCue", dependencies: ["ClockCueCore"]),
        .testTarget(name: "ClockCueCoreTests", dependencies: ["ClockCueCore"]),
    ],
    swiftLanguageModes: [.v5]
)
