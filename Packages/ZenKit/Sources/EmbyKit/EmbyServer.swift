@_exported import MediaBrowserKit
import Foundation
import ZenCore

/// `MediaServer` over Emby 4.x's HTTP API. Emby has no trickplay tiles (its BIF scrubbing
/// thumbnails are left out) and no Quick Connect; intro and credits come from chapter markers.
public struct EmbyServer: MediaServer {
    let core: ServerCore

    public init(account: Account, device: ClientDevice, session: URLSession? = nil) {
        core = ServerCore(dialect: .emby, account: account, device: device, session: session ?? Connection.defaultSession)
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
}

/// Finding an Emby server and getting an `Account` from it with a username and password.
/// Emby has no Quick Connect or device-code sign-in for local users: its only PIN sign-in
/// goes through an emby.media Connect account.
public struct EmbySignIn: Sendable {
    let core: SignInCore
    public var device: ClientDevice { core.device }

    public init(device: ClientDevice, session: URLSession = .shared) {
        core = SignInCore(dialect: .emby, device: device, session: session)
    }

    /// Broadcasts `who is EmbyServer?` on UDP 7359 and reports each server once as it answers.
    public static func discover(timeout: Duration = .seconds(2)) -> AsyncStream<DiscoveryEvent> {
        SignInCore.discover(.emby, timeout: timeout)
    }

    /// Checks a hand-typed address the same way `JellyfinSignIn` does; Emby uses the same ports.
    public func checkAddress(_ text: String) async throws -> ServerInfo { try await core.checkAddress(text) }

    public func signIn(to server: ServerInfo, username: String, password: String) async throws -> Account {
        try await core.signIn(to: server, username: username, password: password)
    }
}
