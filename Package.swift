// swift-tools-version: 6.0
//
// WalkingPadRemote: read-only diagnostics (Phase 2) for KingSmith WalkingPad treadmills.
// Zero third-party dependencies by design (see SECURITY_AUDIT.md §6).
// NOT COMPILED in the environment that produced it - run `swift build && swift test` on macOS first.
import PackageDescription

let package = Package(
    name: "WalkingPadRemote",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "WalkingPadKit", targets: ["WalkingPadKit"]),
        .executable(name: "walkingpad-probe", targets: ["walkingpad-probe"]),
    ],
    targets: [
        .target(name: "WalkingPadKit"),
        .executableTarget(name: "walkingpad-probe", dependencies: ["WalkingPadKit"]),
        .testTarget(name: "WalkingPadKitTests", dependencies: ["WalkingPadKit"]),
    ]
)
