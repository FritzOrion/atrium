// swift-tools-version: 6.2
// HQKit: everything except the thin app targets. See CLAUDE.md ("Architecture") and ADR 0002.
import PackageDescription

/// Targets that need no Apple frameworks. They also build and run their tests on Linux, in Docker
/// (`make test-docker`, ADR 0014).
let portableTargets: [Target] = [
    .target(name: "Core"),
    // HQ's sealed-value format (ADR 0017). Its encryption needs CryptoKit, so that part is Apple-only.
    .target(name: "Sealing"),

    .testTarget(name: "CoreTests", dependencies: ["Core"]),
    .testTarget(name: "SealingTests", dependencies: ["Sealing"]),
]

/// Everything that needs SwiftUI or other Apple frameworks.
let appleTargets: [Target] = [
    // Platform
    .target(name: "DesignSystem", dependencies: ["Core"]),
    .target(name: "ModuleKit", dependencies: ["Core", "DesignSystem"]),
    .target(name: "Shell", dependencies: ["Core", "DesignSystem", "Encryption", "ModuleKit"]),
    // HQ's database: SQLiteData, with the SQL functions that seal and open synced values (ADR 0003, 0017).
    .target(
        name: "Persistence",
        dependencies: [
            "Core", "Sealing",
            .product(name: "GRDB", package: "GRDB.swift"),
            .product(name: "SQLiteData", package: "sqlite-data"),
        ]
    ),
    // The key and the recovery code: setting them up, recovering, and what Settings and Today show (ADR 0018).
    .target(
        name: "Encryption",
        dependencies: [
            "Core", "DesignSystem", "Persistence", "Sealing",
            .product(name: "GRDB", package: "GRDB.swift"),
        ]
    ),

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
    .testTarget(name: "ShellTests", dependencies: ["Core", "DesignSystem", "Encryption", "ModuleKit", "Shell"]),
    .testTarget(
        name: "PersistenceTests",
        dependencies: [
            "Persistence", "Sealing",
            .product(name: "GRDB", package: "GRDB.swift"),
            .product(name: "SQLiteData", package: "sqlite-data"),
        ]
    ),
    .testTarget(
        name: "EncryptionTests",
        dependencies: [
            "Core", "DesignSystem", "Encryption", "Persistence", "Sealing",
            .product(name: "GRDB", package: "GRDB.swift"),
        ]
    ),
    .testTarget(
        name: "FeatureTests", dependencies: ["Core", "ModuleKit", "Dashboard", "DesignGallery", "Placeholders"]),
    .testTarget(name: "AppModulesTests", dependencies: ["ModuleKit", "AppModules"]),
    .testTarget(
        name: "SnapshotTests",
        dependencies: [
            "Core", "DesignSystem", "ModuleKit", "Dashboard", "DesignGallery", "Encryption", "Placeholders", "Sealing",
            .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
        ],
        exclude: ["__Snapshots__"]
    ),
]

#if os(Linux)
let package = Package(
    name: "HQKit",
    products: [.library(name: "HQKit", targets: ["Core", "Sealing"])],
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
                "Core", "Sealing", "DesignSystem", "ModuleKit", "Shell", "Persistence", "Encryption", "Dashboard",
                "DesignGallery", "Placeholders", "AppModules",
            ]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.6.0"),
        .package(url: "https://github.com/pointfreeco/sqlite-data", from: "1.13.0"),
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.18.0"),
    ],
    targets: portableTargets + appleTargets
)
#endif
