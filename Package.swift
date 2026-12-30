// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MagpieUsage",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MagpieUsageCore",
            targets: ["MagpieUsageCore"]
        ),
        .executable(
            name: "MagpieUsage",
            targets: ["MagpieUsageApp"]
        )
    ],
    targets: [
        .target(
            name: "MagpieUsageCore",
            path: "Sources/MagpieUsageCore"
        ),
        .executableTarget(
            name: "MagpieUsageApp",
            dependencies: ["MagpieUsageCore"],
            path: "Sources/MagpieUsageApp",
            resources: [
                .copy("Resources")
            ]
        ),
        .testTarget(
            name: "MagpieUsageCoreTests",
            dependencies: ["MagpieUsageCore"],
            path: "Tests/MagpieUsageCoreTests"
        )
    ]
)
