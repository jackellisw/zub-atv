@_exported import MediaBrowserKit
import Foundation
import ZenCore

/// `MediaServer` over Jellyfin 12.x's HTTP API.
public struct JellyfinServer: MediaServer {
    let core: ServerCore

    public init(account: Account, device: ClientDevice, session: URLSession? = nil) {
        core = ServerCore(dialect: .jellyfin, account: account, device: device, session: session ?? Connection.defaultSession)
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
    public func details(for item: ItemID, media: ItemID?) async throws -> ItemDetails { try await core.details(for: item, media: media) }
    public func similar(to item: ItemID) async throws -> [MediaItem] { try await core.similar(to: item) }
    public func titles(featuring person: ItemID) async throws -> [MediaItem] { try await core.titles(featuring: person) }
    public func localTrailers(of item: ItemID) async throws -> [ItemID] { try await core.localTrailers(of: item) }
    public func themeSong(of item: ItemID) async throws -> URL? { try await core.themeSong(of: item) }
    public func playbackSource(for item: ItemID) async throws -> PlaybackSource { try await core.playbackSource(for: item) }
    public func report(_ event: PlaybackEvent, for origin: PlaybackOrigin) async throws { try await core.report(event, for: origin) }
    public func setPlayed(_ played: Bool, item: ItemID) async throws { try await core.setPlayed(played, item: item) }
    public func signOut() async throws { try await core.signOut() }
    public func imageURL(_ ref: ImageRef, maxWidth: Int) -> URL { core.imageURL(ref, maxWidth: maxWidth) }

    /// Approves a Quick Connect code another client is showing (Seerr's, for one), as this user.
    public func authorizeQuickConnect(code: String) async throws {
        try await connection.send("POST", "/QuickConnect/Authorize", ["code": code])
    }
}
