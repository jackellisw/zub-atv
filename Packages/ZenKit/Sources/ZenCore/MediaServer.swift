import Foundation

/// A media server the app can browse and play from. Jellyfin implements it
/// first; Emby and Plex implement it later. The app only talks to this.
public protocol MediaServer: Sendable {
    var account: Account { get }

    func libraries() async throws -> [Library]

    /// Every item in a library, in pages, for the one-time full sync.
    func allItems(in library: Library) -> AsyncThrowingStream<[MediaItem], Error>

    /// Items added or changed since `since`, plus fresh user data.
    func changes(since: Date) async throws -> ChangeSet

    /// Ids currently on the server for a library, to detect deletions cheaply.
    func itemIDs(in library: Library) async throws -> Set<ItemID>

    func continueWatching() async throws -> [MediaItem]
    func nextUp() async throws -> [MediaItem]

    func children(of item: ItemID) async throws -> [MediaItem]

    func playbackSource(for item: ItemID) async throws -> PlaybackSource

    func report(_ event: PlaybackEvent, for origin: PlaybackOrigin) async throws
    func setPlayed(_ played: Bool, item: ItemID) async throws

    func imageURL(_ ref: ImageRef, maxWidth: Int) -> URL
}

public struct ChangeSet: Sendable {
    public var items: [MediaItem]
    public var serverTime: Date
    public init(items: [MediaItem], serverTime: Date) { self.items = items; self.serverTime = serverTime }
}
