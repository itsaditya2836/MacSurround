// swift-tools-version:5.9
// Only for testing the timing code with `swift test`. The app itself is built from MacSurround.xcodeproj.
import PackageDescription

let package = Package(
    name: "MacSurroundCore",
    platforms: [.macOS("15.0")],
    targets: [
        .target(name: "Core", path: "Core"),
        .testTarget(name: "CoreTests", dependencies: ["Core"], path: "Tests/CoreTests"),
    ]
)
