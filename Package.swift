// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "OnlyUsage",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "only-usage-import", targets: ["OnlyUsageImport"]),
        .library(
            name: "OnlyUsageCore",
            targets: ["OnlyUsageCore"]
        ),
        .executable(
            name: "OnlyUsage",
            targets: ["OnlyUsageApp"]
        )
    ],
    targets: [
        .target(
            name: "OnlyUsageCore",
            path: "Sources/OnlyUsageCore"
        ),
        .executableTarget(
            name: "OnlyUsageApp",
            dependencies: ["OnlyUsageCore"],
            path: "Sources/OnlyUsageApp",
            resources: [
                .copy("Resources")
            ]
        ),
        .executableTarget(name: "OnlyUsageImport", dependencies: ["OnlyUsageCore"]),
        .testTarget(name: "OnlyUsageImportTests", dependencies: ["OnlyUsageImport", "OnlyUsageCore"]),
        .testTarget(name: "OnlyUsageAppTests", dependencies: ["OnlyUsageApp", "OnlyUsageCore"]),
        .testTarget(
            name: "OnlyUsageCoreTests",
            dependencies: ["OnlyUsageCore"],
            path: "Tests/OnlyUsageCoreTests"
        )
    ]
)
