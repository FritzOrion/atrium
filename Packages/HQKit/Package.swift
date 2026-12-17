// swift-tools-version: 6.2
// HQKit: everything except the thin app targets. See CLAUDE.md ("Architecture") and ADR 0002.
import PackageDescription

/// Targets that need no Apple frameworks. They also build and run their tests on Linux, in Docker
/// (`make test-docker`, ADR 0014).
let portableTargets: [Target] = [
    .target(name: "Core"),
    .testTarget(name: "CoreTests", dependencies: ["Core"]),
]

/// Everything that needs SwiftUI or other Apple frameworks.
let appleTargets: [Target] = [
    // Platform
    .target(name: "DesignSystem", dependencies: ["Core"]),
    .target(name: "ModuleKit", dependencies: ["Core", "DesignSystem"]),
    .target(name: "Shell", dependencies: ["Core", "DesignSystem", "ModuleKit"]),

    // Features. They never import each other (CLAUDE.md).
    .target(
        name: "Dashboard", dependencies: ["Core", "DesignSystem", "ModuleKit"], path: "Sources/Features/Dashboard"),
    .target(
        name: "DesignGallery",
        dependencies: ["Core", "DesignSystem", "ModuleKit"],
        path: "Sources/Features/DesignGallery"
    ),
    .target(
        name: "Placeholders",
        dependencies: ["Core", "DesignSystem", "ModuleKit"],
        path: "Sources/Features/Placeholders"
    ),

    // The list of modules in the app. The only target that knows every feature.
    .target(name: "AppModules", dependencies: ["ModuleKit", "Dashboard", "DesignGallery", "Placeholders"]),

    // Tests
    .testTarget(name: "DesignSystemTests", dependencies: ["Core", "DesignSystem"]),
    .testTarget(name: "ModuleKitTests", dependencies: ["Core", "DesignSystem", "ModuleKit"]),
    .testTarget(name: "ShellTests", dependencies: ["Core", "DesignSystem", "ModuleKit", "Shell"]),
    .testTarget(
        name: "FeatureTests", dependencies: ["Core", "ModuleKit", "Dashboard", "DesignGallery", "Placeholders"]),
    .testTarget(name: "AppModulesTests", dependencies: ["ModuleKit", "AppModules"]),
    .testTarget(
        name: "SnapshotTests",
        dependencies: [
            "Core", "DesignSystem", "ModuleKit", "Dashboard", "DesignGallery", "Placeholders",
            .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
        ],
        exclude: ["__Snapshots__"]
    ),
]

#if os(Linux)
let package = Package(
    name: "HQKit",
    products: [.library(name: "HQKit", targets: ["Core"])],
    targets: portableTargets
)
#else
let package = Package(
    name: "HQKit",
    defaultLocalization: "en",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(
            name: "HQKit",
            targets: [
                "Core", "DesignSystem", "ModuleKit", "Shell", "Dashboard", "DesignGallery", "Placeholders",
                "AppModules",
            ]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.18.0")
    ],
    targets: portableTargets + appleTargets
)
#endif
