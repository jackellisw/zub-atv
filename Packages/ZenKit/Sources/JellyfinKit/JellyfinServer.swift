@_exported import MediaBrowserKit
import Foundation
import ZenCore

public typealias JellyfinDevice = ClientDevice
public typealias JellyfinError = MediaBrowserError

extension MediaBrowserError {
    /// Something answered at the address, but not a Jellyfin server.
    public static func notJellyfin(_ url: URL) -> Self { .wrongServer(url) }
}

extension Connection {
    init(baseURL: URL, device: ClientDevice, token: String?, session: URLSession) {
        self.init(dialect: .jellyfin, baseURL: baseURL, device: device, token: token, session: session)
    }
}

/// `MediaServer` over Jellyfin 12.x's HTTP API.
public struct JellyfinServer: MediaServer {
    let core: ServerCore

    public init(account: Account, device: JellyfinDevice, session: URLSession = .shared) {
        core = ServerCore(dialect: .jellyfin, account: account, device: device, session: session)
    }

    public var account: Account { core.account }
    var connection: Connection { core.connection }

    public func libraries() async throws -> [Library] { try await core.libraries() }
    public func allItems(in library: Library) -> AsyncThrowingStream<[MediaItem], Error> { core.allItems(in: library) }
    public func fingerprints(in library: Library) async throws -> [ItemFingerprint] { try await core.fingerprints(in: library) }
    public func items(_ ids: [ItemID]) async throws -> [MediaItem] { try await core.items(ids) }
    public func continueWatching() async throws -> [MediaItem] { try await core.continueWatching() }
    public func nextUp() async throws -> [MediaItem] { try await core.nextUp() }
    public func children(of item: ItemID) async throws -> [MediaItem] { try await core.children(of: item) }
    public func playbackSource(for item: ItemID) async throws -> PlaybackSource { try await core.playbackSource(for: item) }
    public func report(_ event: PlaybackEvent, for origin: PlaybackOrigin) async throws { try await core.report(event, for: origin) }
    public func setPlayed(_ played: Bool, item: ItemID) async throws { try await core.setPlayed(played, item: item) }
    public func imageURL(_ ref: ImageRef, maxWidth: Int) -> URL { core.imageURL(ref, maxWidth: maxWidth) }

    /// Approves a Quick Connect code another client is showing (Seerr's, for one), as this user.
    public func authorizeQuickConnect(code: String) async throws {
        try await connection.send("POST", "/QuickConnect/Authorize", ["code": code])
    }
}
