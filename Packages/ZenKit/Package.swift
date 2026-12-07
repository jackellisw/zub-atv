// swift-tools-version: 6.0
import PackageDescription

// Modules are split so other servers (Emby, Plex) slot in beside Jellyfin
// without touching the app. Everything except the player builds on macOS too,
// so `swift test` runs on the Mac without a simulator.
let package = Package(
    name: "ZenKit",
    platforms: [.tvOS("27.0"), .macOS("26.0")],
    products: [
        .library(name: "ZenCore", targets: ["ZenCore"]),
        .library(name: "ZenCache", targets: ["ZenCache"]),
        .library(name: "JellyfinKit", targets: ["JellyfinKit"]),
        .library(name: "SeerrKit", targets: ["SeerrKit"]),
        .library(name: "AddonKit", targets: ["AddonKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
    ],
    targets: [
        .target(name: "ZenCore"),
        .target(name: "ZenCache", dependencies: ["ZenCore", .product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "ZenCoreTests", dependencies: ["ZenCore"]),
        .testTarget(name: "ZenCacheTests", dependencies: ["ZenCache"]),
        // The only module that knows Jellyfin's wire format.
        .target(name: "JellyfinKit", dependencies: ["ZenCore"]),
        .testTarget(name: "JellyfinKitTests", dependencies: ["JellyfinKit"], resources: [.copy("Fixtures")]),
        // TMDB discover, search and requests, all through Seerr. Talks to Jellyfin only
        // through the approver closure Quick Connect sign-in takes.
        .target(name: "SeerrKit"),
        .testTarget(name: "SeerrKitTests", dependencies: ["SeerrKit", "JellyfinKit"], resources: [.copy("Fixtures")]),
        // The Stremio addon protocol: install links, stream lookup, local addon progress.
        .target(name: "AddonKit", dependencies: ["ZenCore"]),
        .testTarget(name: "AddonKitTests", dependencies: ["AddonKit"], resources: [.copy("Fixtures")]),
    ]
)
