// swift-tools-version: 6.0
import PackageDescription

// Modules are split so other servers (Emby, Plex) slot in beside Jellyfin
// without touching the app. ZenPlayer links MPVKit on tvOS only; its pure logic
// builds on macOS too, so `swift test` runs on the Mac without a simulator.
let package = Package(
    name: "ZenKit",
    platforms: [.tvOS("27.0"), .macOS("26.0")],
    products: [
        .library(name: "ZenCore", targets: ["ZenCore"]),
        .library(name: "ZenCache", targets: ["ZenCache"]),
        .library(name: "JellyfinKit", targets: ["JellyfinKit"]),
        .library(name: "EmbyKit", targets: ["EmbyKit"]),
        .library(name: "SeerrKit", targets: ["SeerrKit"]),
        .library(name: "AddonKit", targets: ["AddonKit"]),
        .library(name: "ZenDiscover", targets: ["ZenDiscover"]),
        .library(name: "ZenPlayer", targets: ["ZenPlayer"]),
        .library(name: "ZenLook", targets: ["ZenLook"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.1"),
        .package(url: "https://github.com/mpvkit/MPVKit.git", exact: "1.1.0-n9.0.2"),
    ],
    targets: [
        .target(name: "ZenCore"),
        .target(name: "ZenCache", dependencies: ["ZenCore", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(
            name: "ZenPlayer",
            dependencies: [
                "ZenCore",
                .product(name: "MPVKit", package: "MPVKit", condition: .when(platforms: [.tvOS])),
            ],
            // UIWindow.avDisplayManager is an AVKit category with no symbol to link against,
            // so an autolinked AVKit gets dropped and the call crashes as an unrecognized selector.
            linkerSettings: [.linkedFramework("AVKit", .when(platforms: [.tvOS]))]
        ),
        .testTarget(name: "ZenCoreTests", dependencies: ["ZenCore"]),
        .testTarget(name: "ZenCacheTests", dependencies: ["ZenCache"]),
        // The wire format Jellyfin and Emby share (Jellyfin forked Emby 3.5), with a `Dialect`
        // for what differs. Its own types stay package-internal; the two kits are the public face.
        .target(name: "MediaBrowserKit", dependencies: ["ZenCore"]),
        .target(name: "JellyfinKit", dependencies: ["MediaBrowserKit"]),
        .testTarget(name: "JellyfinKitTests", dependencies: ["JellyfinKit", "ZenCache", "ZenPlayer"], resources: [.copy("Fixtures")]),
        .target(name: "EmbyKit", dependencies: ["MediaBrowserKit"]),
        .testTarget(name: "EmbyKitTests", dependencies: ["EmbyKit"], resources: [.copy("Fixtures")]),
        // TMDB discover, search and requests, all through Seerr. Talks to Jellyfin only
        // through the approver closure Quick Connect sign-in takes.
        .target(name: "SeerrKit"),
        .testTarget(name: "SeerrKitTests", dependencies: ["SeerrKit", "JellyfinKit"], resources: [.copy("Fixtures")]),
        // The Stremio addon protocol: install links, stream lookup, local addon progress.
        .target(name: "AddonKit", dependencies: ["ZenCore"]),
        .testTarget(name: "AddonKitTests", dependencies: ["AddonKit"], resources: [.copy("Fixtures")]),
        // Where Seerr's TMDB titles meet the library cache and the addons: the on-server rule,
        // search merging, addon episode resume.
        .target(name: "ZenDiscover", dependencies: ["ZenCache", "SeerrKit", "AddonKit"]),
        .testTarget(name: "ZenDiscoverTests", dependencies: ["ZenDiscover"]),
        .testTarget(name: "ZenPlayerTests", dependencies: ["ZenPlayer"]),
        // Presets: the built-in customisation options and the small store that keeps them.
        .target(name: "ZenLook", dependencies: ["ZenCore"]),
        .testTarget(name: "ZenLookTests", dependencies: ["ZenLook"]),
    ]
)
