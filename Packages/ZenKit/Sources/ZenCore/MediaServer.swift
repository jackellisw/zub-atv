import Foundation

/// A media server the app can browse and play from. Jellyfin implements it
/// first; Emby and Plex implement it later. The app only talks to this.
public protocol MediaServer: Sendable {
    var account: Account { get }

    func libraries() async throws -> [Library]

    /// Every item in a library, in pages, for the one-time full sync.
    func allItems(in library: Library) -> AsyncThrowingStream<[MediaItem], Error>

    /// One cheap row per item for the launch sweep. Comparing it with the cache
    /// finds new items, changed metadata (etag), deletions and watched-state changes,
    /// none of which Jellyfin's date filters report on their own.
    func fingerprints(in library: Library) async throws -> [ItemFingerprint]

    /// Full rows for items the sweep found new or changed.
    func items(_ ids: [ItemID]) async throws -> [MediaItem]

    func continueWatching() async throws -> [MediaItem]
    func nextUp() async throws -> [MediaItem]

    func children(of item: ItemID) async throws -> [MediaItem]

    func playbackSource(for item: ItemID) async throws -> PlaybackSource

    func report(_ event: PlaybackEvent, for origin: PlaybackOrigin) async throws
    func setPlayed(_ played: Bool, item: ItemID) async throws

    /// Ends this device's session on the server; the token stops working.
    func signOut() async throws

    func imageURL(_ ref: ImageRef, maxWidth: Int) -> URL
}

public struct ItemFingerprint: Hashable, Sendable {
    public var id: ItemID
    public var etag: String?
    public var userData: UserData
    public init(id: ItemID, etag: String?, userData: UserData) { self.id = id; self.etag = etag; self.userData = userData }
}
