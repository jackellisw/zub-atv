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
    ],
    targets: [
        .target(name: "ZenCore"),
        .testTarget(name: "ZenCoreTests", dependencies: ["ZenCore"]),
    ]
)
