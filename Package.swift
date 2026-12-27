// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MicaCore",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "MicaCore", targets: ["MicaCore"]),
        .library(name: "MicaBackend", targets: ["MicaBackend"])
    ],
    dependencies: [.package(path: "legacy/nobadge-core")],
    targets: [
        .target(name: "MicaCore"),
        // Build 17's types are internal. Compile the frozen subset directly in
        // the adapter module instead of exporting or forking its implementation.
        .target(name: "MicaBackend", dependencies: [
            "MicaCore", .product(name: "NoBadgeCore", package: "nobadge-core")
        ], path: ".", exclude: [
            "App", "Finder", "Shared", "Mica.xcodeproj",
            "Tests", "Sources/MicaCore", "legacy/ctrl-wheel", "legacy/nobadge-core",
            "legacy/clickmate-core/Tests", "legacy/clickmate-core/Package.swift",
            "legacy/clickmate-core/LICENSE", "legacy/clickmate-core/SOURCE_MANIFEST.sha256",
            "legacy/clickmate-core/MIGRATION_INVENTORY.md", "legacy/clickmate-core/MIGRATION_SOURCE.md",
            "docs", "scripts", "tasks", "STATE.md", "README.md", "AGENTS.md", "TODO.md", "ROADMAP.md"
        ], sources: ["Sources/MicaBackend", "legacy/clickmate-core/Sources/ClickMateCoreBaseline"],
           resources: [.copy("NoBadge/Resources/Compatibility.json")]),
        .testTarget(name: "MicaCoreTests", dependencies: ["MicaCore"]),
        .testTarget(name: "MicaBackendTests", dependencies: [
            "MicaBackend", .product(name: "NoBadgeCore", package: "nobadge-core")
        ])
    ]
)
