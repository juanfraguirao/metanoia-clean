// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MetanoiaClean",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "MetanoiaClean",
            path: "Sources/MetanoiaClean",
            resources: [.process("Resources")],
            swiftSettings: [.enableUpcomingFeature("StrictConcurrency")]
        ),
        .testTarget(
            name: "MetanoiaCleanTests",
            dependencies: ["MetanoiaClean"],
            path: "Tests/MetanoiaCleanTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
