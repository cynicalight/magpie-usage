// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "UsageInMenu",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "usage-in-menu-import", targets: ["UsageInMenuImport"]),
        .library(
            name: "UsageInMenuCore",
            targets: ["UsageInMenuCore"]
        ),
        .executable(
            name: "UsageInMenu",
            targets: ["UsageInMenuApp"]
        )
    ],
    targets: [
        .target(
            name: "UsageInMenuCore",
            path: "Sources/UsageInMenuCore"
        ),
        .executableTarget(
            name: "UsageInMenuApp",
            dependencies: ["UsageInMenuCore"],
            path: "Sources/UsageInMenuApp",
            resources: [
                .copy("Resources")
            ]
        ),
        .executableTarget(name: "UsageInMenuImport", dependencies: ["UsageInMenuCore"]),
        .testTarget(name: "UsageInMenuImportTests", dependencies: ["UsageInMenuImport", "UsageInMenuCore"]),
        .testTarget(
            name: "UsageInMenuCoreTests",
            dependencies: ["UsageInMenuCore"],
            path: "Tests/UsageInMenuCoreTests"
        )
    ]
)
