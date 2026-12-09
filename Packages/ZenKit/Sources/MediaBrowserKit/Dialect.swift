import ZenCore

/// Everything that differs between Jellyfin and Emby on the wire. The rest of this module
/// is shared, because Jellyfin began as a fork of Emby 3.5 and both still speak its API.
///
/// Differences that need no switch live in the data instead: only Jellyfin sends `Trickplay`
/// and `VideoRangeType`, only Emby sends `ExtendedVideoType` and chapter `MarkerType`s.
package enum Dialect: Sendable, CaseIterable {
    case jellyfin, emby

    /// Which server sent `/System/Info/Public`, by its `ProductName`. Jellyfin sends
    /// `"Jellyfin Server"`; Emby sends no product name at all.
    init?(product name: String?) {
        switch name {
        case nil: self = .emby
        case let name? where name.contains("Jellyfin"): self = .jellyfin
        case let name? where name.contains("Emby"): self = .emby
        default: return nil
        }
    }

    package var kind: ServerKind {
        switch self {
        case .jellyfin: .jellyfin
        case .emby: .emby
        }
    }

    var discoveryProbe: String {
        switch self {
        case .jellyfin: "who is JellyfinServer?"
        case .emby: "who is EmbyServer?"
        }
    }

    /// The query key for a token in a URL. Jellyfin 12 rejects Emby's `api_key`, and Emby rejects `ApiKey`.
    var tokenQueryKey: String {
        switch self {
        case .jellyfin: "ApiKey"
        case .emby: "api_key"
        }
    }

    /// Jellyfin 10.9 moved these routes out from under `/Users/{id}`; Emby kept them there.
    func path(_ route: UserRoute, user: UserID) -> String {
        switch (self, route) {
        case (.jellyfin, .views): "/UserViews"
        case (.jellyfin, .resume): "/UserItems/Resume"
        case (.jellyfin, .item(let id)): "/Items/\(id)"
        case (.jellyfin, .played(let id)): "/UserPlayedItems/\(id)"
        case (.jellyfin, .localTrailers(let id)): "/Items/\(id)/LocalTrailers"
        case (.emby, .views): "/Users/\(user)/Views"
        case (.emby, .resume): "/Users/\(user)/Items/Resume"
        case (.emby, .item(let id)): "/Users/\(user)/Items/\(id)"
        case (.emby, .played(let id)): "/Users/\(user)/PlayedItems/\(id)"
        case (.emby, .localTrailers(let id)): "/Users/\(user)/Items/\(id)/LocalTrailers"
        }
    }

    /// Next Up without in-progress or rewatched episodes. Emby 4.10's default Next Up came
    /// back empty on the test server even after a full playback; its own web app asks for the legacy one.
    var nextUpQuery: [String: String] {
        switch self {
        case .jellyfin: ["enableResumable": "false", "enableRewatching": "false"]
        case .emby: ["LegacyNextUp": "true"]
        }
    }

    /// Jellyfin keeps intro and credits in `/MediaSegments`; Emby keeps them as chapter markers.
    var hasMediaSegments: Bool { self == .jellyfin }
}

package enum UserRoute {
    case views, resume
    case item(ItemID)
    case played(ItemID)
    case localTrailers(ItemID)
}
