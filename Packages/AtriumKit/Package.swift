// swift-tools-version: 6.2
// AtriumKit: everything except the thin app targets. See CLAUDE.md ("Architecture") and ADR 0002.
import PackageDescription

/// Targets that need no Apple frameworks. They also build and run their tests on Linux, in Docker
/// (`make test-docker`, ADR 0014).
let portableTargets: [Target] = [
    .target(name: "Core"),
    // Atrium's sealed-value format (ADR 0017). Its encryption needs CryptoKit, so that part is Apple-only.
    .target(name: "Sealing"),
    // What Atrium knows about a site it shows in a tab, such as ChatGPT: which pages stay in the tab, which ask
    // the owner to sign in, and the record of sign-ins (spike C1).
    .target(name: "EmbeddedSites", dependencies: ["Core"]),
    // The rules of planning a day: what's on today, what repeats, free time, and reading "tomorrow at 3pm".
    .target(name: "Planning"),

    .testTarget(name: "CoreTests", dependencies: ["Core"]),
    .testTarget(name: "SealingTests", dependencies: ["Sealing"]),
    .testTarget(name: "EmbeddedSitesTests", dependencies: ["Core", "EmbeddedSites"]),
    .testTarget(name: "PlanningTests", dependencies: ["Planning"]),
]

/// Everything that needs SwiftUI or other Apple frameworks.
let appleTargets: [Target] = [
    // Platform
    .target(name: "DesignSystem", dependencies: ["Core"]),
    .target(name: "ModuleKit", dependencies: ["Core", "DesignSystem"]),
    .target(name: "Shell", dependencies: ["Core", "DesignSystem", "Encryption", "ModuleKit", "Sync"]),
    // Atrium's database: SQLiteData, with the SQL functions that seal and open synced values (ADR 0003, 0017).
    .target(
        name: "Persistence",
        dependencies: [
            "Core", "Sealing",
            .product(name: "GRDB", package: "GRDB.swift"),
            .product(name: "SQLiteData", package: "sqlite-data"),
        ]
    ),
    // Sync (ADR 0024): the engine that passes sealed changes between this device and the sync service, when it runs, and
    // what Settings and Today show about it.
    .target(
        name: "Sync",
        dependencies: ["Core", "DesignSystem", "Persistence", "Sealing", .product(name: "GRDB", package: "GRDB.swift")]
    ),
    // The key and the recovery code: setting them up, recovering, and what Settings and Today show (ADR 0018).
    .target(name: "Encryption", dependencies: ["Core", "DesignSystem", "Persistence", "Sealing"]),
    // Websites in tabs, such as ChatGPT, through WebKit: each with its own saved sign-in, and never scripted
    // (spike C1).
    .target(name: "WebEmbedding", dependencies: ["Core", "EmbeddedSites"]),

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
    // The Assistant: ChatGPT and Claude in tabs (spike C1). The assistant that knows Atrium arrives in Phase 2.
    .target(
        name: "AIHub",
        dependencies: ["Core", "DesignSystem", "EmbeddedSites", "ModuleKit", "WebEmbedding"],
        path: "Sources/Features/AIHub"
    ),

    // Planning the day (Phase 1A): the tasks and what repeats, and everything the owner does with them.
    .target(
        name: "Planner",
        dependencies: [
            "Persistence", "Planning", "Sealing",
            .product(name: "GRDB", package: "GRDB.swift"),
            .product(name: "SQLiteData", package: "sqlite-data"),
        ],
        path: "Sources/Features/Planner"
    ),

    // Sync by hand, with made-up lists and notes. Only the sync test app has it (`App/SyncTest`), never Atrium.
    .target(
        name: "SyncTest",
        dependencies: [
            "Core", "DesignSystem", "ModuleKit", "Persistence", "Sealing", "Sync",
            .product(name: "GRDB", package: "GRDB.swift"),
            .product(name: "SQLiteData", package: "sqlite-data"),
        ]
    ),

    // The list of modules in the app. The only target that knows every feature.
    .target(name: "AppModules", dependencies: ["ModuleKit", "AIHub", "Dashboard", "DesignGallery", "Placeholders"]),

    // Tests
    .testTarget(name: "DesignSystemTests", dependencies: ["Core", "DesignSystem"]),
    .testTarget(name: "ModuleKitTests", dependencies: ["Core", "DesignSystem", "ModuleKit"]),
    .testTarget(
        name: "ShellTests",
        dependencies: ["Core", "DesignSystem", "Encryption", "ModuleKit", "Persistence", "Shell", "Sync"]),
    .testTarget(
        name: "PersistenceTests",
        dependencies: [
            "Persistence", "Sealing",
            .product(name: "GRDB", package: "GRDB.swift"),
            .product(name: "SQLiteData", package: "sqlite-data"),
        ]
    ),
    .testTarget(
        name: "PlannerTests",
        dependencies: [
            "Persistence", "Planner", "Planning", "Sealing",
            .product(name: "GRDB", package: "GRDB.swift"),
            .product(name: "SQLiteData", package: "sqlite-data"),
        ]
    ),
    .testTarget(
        name: "SyncTests",
        dependencies: [
            "DesignSystem", "Encryption", "Persistence", "Planner", "Planning", "Sealing", "Sync",
            .product(name: "GRDB", package: "GRDB.swift"),
            .product(name: "SQLiteData", package: "sqlite-data"),
        ]
    ),
    .testTarget(
        name: "SyncTestTests",
        dependencies: [
            "ModuleKit", "Persistence", "SyncTest",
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
    .testTarget(name: "WebEmbeddingTests", dependencies: ["Core", "EmbeddedSites", "WebEmbedding"]),
    .testTarget(
        name: "FeatureTests",
        dependencies: ["Core", "EmbeddedSites", "ModuleKit", "AIHub", "Dashboard", "DesignGallery", "Placeholders"]
    ),
    .testTarget(name: "AppModulesTests", dependencies: ["ModuleKit", "AppModules"]),
    .testTarget(
        name: "SnapshotTests",
        dependencies: [
            "Core", "DesignSystem", "EmbeddedSites", "ModuleKit", "AIHub", "Dashboard", "DesignGallery", "Encryption",
            "Persistence", "Placeholders", "Sealing", "Sync", "WebEmbedding",
            .product(name: "SnapshotTesting", package: "swift-snapshot-testing"),
        ],
        exclude: ["__Snapshots__"]
    ),
]

#if os(Linux)
let package = Package(
    name: "AtriumKit",
    products: [.library(name: "AtriumKit", targets: ["Core", "Sealing", "EmbeddedSites", "Planning"])],
    targets: portableTargets
)
#else
let package = Package(
    name: "AtriumKit",
    defaultLocalization: "en",
    platforms: [.iOS("27.0"), .macOS("27.0")],
    products: [
        .library(
            name: "AtriumKit",
            targets: [
                "Core", "Sealing", "EmbeddedSites", "Planning", "DesignSystem", "ModuleKit", "Shell", "Persistence",
                "Sync",
                "Encryption", "WebEmbedding", "AIHub", "Dashboard", "DesignGallery", "Placeholders", "Planner",
                "AppModules",
            ]
        ),
        // Not in Atrium: the sync test app's own module.
        .library(name: "SyncTestKit", targets: ["SyncTest"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "7.6.0"),
        .package(url: "https://github.com/pointfreeco/sqlite-data", from: "1.13.0"),
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing", from: "1.18.0"),
    ],
    targets: portableTargets + appleTargets
)
#endif
