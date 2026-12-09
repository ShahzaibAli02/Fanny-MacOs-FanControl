// swift-tools-version:5.9
//
// This package exists only to unit-test the Foundation-only control logic in
// `Core/Control/`. The app itself is still built by `build.sh`, which compiles
// `Core/Control/*.swift` directly into the app binary.
//
//   swift test
//
import PackageDescription

let package = Package(
    name: "FanControl",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "FanCore", path: "Core/Control"),
        .testTarget(name: "FanCoreTests", dependencies: ["FanCore"], path: "Tests/FanCoreTests"),
    ]
)
