// swift-tools-version: 6.2
import PackageDescription

/// Platform-neutral Cookerz logic: models, folder store, FTS5 search index,
/// image processing and ingredient scaling. Shared by the iOS app and the
/// future macOS target. No third-party dependencies.
let package = Package(
    name: "CookerzCore",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
        .visionOS(.v26),
    ],
    products: [
        .library(name: "CookerzCore", targets: ["CookerzCore"]),
    ],
    targets: [
        .target(
            name: "CookerzCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "CookerzCoreTests",
            dependencies: ["CookerzCore"]
        ),
    ]
)
