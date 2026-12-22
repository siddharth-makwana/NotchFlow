// swift-tools-version:5.10
// Used for the unit tests of the pure logic in Sources/Core.
// The app itself is built by NotchFlow.xcodeproj (see scripts/build.sh).
import PackageDescription

let package = Package(
    name: "NotchFlowCore",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "NotchFlowCore", path: "Sources/Core"),
        .testTarget(name: "NotchFlowCoreTests", dependencies: ["NotchFlowCore"], path: "Tests/CoreTests"),
    ]
)
