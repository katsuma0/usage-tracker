// swift-tools-version:5.9
// Builds and tests the platform-neutral core without Xcode: `swift test`.
// The app itself lives in UsageTracker.xcodeproj.
import PackageDescription

let package = Package(
    name: "UsageCore",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "UsageCore",
            path: "UsageTracker/Core",
            swiftSettings: [.define("DIRECT_BUILD")]
        ),
        .testTarget(
            name: "UsageCoreTests",
            dependencies: ["UsageCore"],
            path: "UsageTrackerTests",
            swiftSettings: [.define("DIRECT_BUILD")]
        ),
    ]
)
