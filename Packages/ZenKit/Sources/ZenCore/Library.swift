import Foundation

public enum ServerKind: String, Codable, Sendable, CaseIterable {
    case jellyfin, emby, plex
}

/// Typed string identifiers, so an item id can never be passed where a user id belongs.
public protocol StringID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible, ExpressibleByStringLiteral
where RawValue == String {}

extension StringID {
    public var description: String { rawValue }
    public init(stringLiteral value: String) { self.init(rawValue: value)! }
}

public struct ServerID: StringID { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue } }
public struct UserID: StringID { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue } }
public struct ItemID: StringID { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue } }

/// Everything stored locally is namespaced by server and user, so profile
/// switching can be added later without a rewrite.
public struct AccountKey: Hashable, Codable, Sendable {
    public let server: ServerID
    public let user: UserID
    public init(server: ServerID, user: UserID) { self.server = server; self.user = user }
    /// Stable string for file names and database keys.
    public var storageKey: String { "\(server.rawValue)-\(user.rawValue)" }
}

public struct Account: Hashable, Codable, Sendable {
    public var kind: ServerKind
    public var server: ServerID
    public var serverName: String
    public var baseURL: URL
    public var user: UserID
    public var userName: String
    public var token: String

    public init(kind: ServerKind, server: ServerID, serverName: String, baseURL: URL, user: UserID, userName: String, token: String) {
        self.kind = kind; self.server = server; self.serverName = serverName; self.baseURL = baseURL
        self.user = user; self.userName = userName; self.token = token
    }

    public var key: AccountKey { AccountKey(server: server, user: user) }
}

public enum LibraryKind: String, Codable, Sendable {
    case movies, shows
}

public struct Library: Identifiable, Hashable, Codable, Sendable {
    public var id: ItemID
    public var name: String
    public var kind: LibraryKind
    public init(id: ItemID, name: String, kind: LibraryKind) { self.id = id; self.name = name; self.kind = kind }
}

public enum ItemKind: String, Codable, Sendable {
    case movie, series, season, episode
}

/// Where an item sits in a show. Movies and series stand alone.
public enum Placement: Hashable, Codable, Sendable {
    case standalone
    case season(seriesID: ItemID, number: Int?)
    case episode(Episode)

    public struct Episode: Hashable, Codable, Sendable {
        public var seriesID: ItemID
        public var seriesName: String
        public var seasonID: ItemID?
        public var season: Int?
        public var number: Int?
        public init(seriesID: ItemID, seriesName: String, seasonID: ItemID?, season: Int?, number: Int?) {
            self.seriesID = seriesID; self.seriesName = seriesName; self.seasonID = seasonID
            self.season = season; self.number = number
        }
    }
}

public enum ImageKind: String, Codable, Sendable, CaseIterable {
    case primary, backdrop, thumb, logo
}

/// Image cache tags per kind. A tag changes when the server's image changes,
/// so (item, kind, tag) is a stable cache key.
public struct ImageTags: Hashable, Codable, Sendable {
    public var tags: [ImageKind: String]
    /// Some kinds fall back to the parent (an episode without a backdrop uses its series').
    public var parentTags: [ImageKind: ImageRef]
    public init(tags: [ImageKind: String] = [:], parentTags: [ImageKind: ImageRef] = [:]) {
        self.tags = tags; self.parentTags = parentTags
    }

    public func ref(_ kind: ImageKind, of item: ItemID) -> ImageRef? {
        if let tag = tags[kind] { return ImageRef(item: item, kind: kind, tag: tag) }
        return parentTags[kind]
    }
}

public struct ImageRef: Hashable, Codable, Sendable {
    public var item: ItemID
    public var kind: ImageKind
    public var tag: String
    public init(item: ItemID, kind: ImageKind, tag: String) { self.item = item; self.kind = kind; self.tag = tag }
}

public struct UserData: Hashable, Codable, Sendable {
    public var played: Bool
    /// Resume position in seconds. Zero means start from the beginning.
    public var position: TimeInterval
    public var lastPlayed: Date?
    public var favorite: Bool
    /// For series and seasons: episodes left to watch.
    public var unplayedCount: Int?

    public init(played: Bool = false, position: TimeInterval = 0, lastPlayed: Date? = nil, favorite: Bool = false, unplayedCount: Int? = nil) {
        self.played = played; self.position = position; self.lastPlayed = lastPlayed
        self.favorite = favorite; self.unplayedCount = unplayedCount
    }

    public var isInProgress: Bool { !played && position > 0 }
}

/// One movie, series, season or episode as the app stores and shows it.
/// Server clients parse into this at the boundary; nothing past the client sees wire types.
public struct MediaItem: Identifiable, Hashable, Codable, Sendable {
    public var id: ItemID
    public var kind: ItemKind
    public var library: ItemID?
    public var placement: Placement
    public var name: String
    public var sortName: String
    public var overview: String?
    public var year: Int?
    public var premiereDate: Date?
    /// Seconds.
    public var runtime: TimeInterval?
    public var officialRating: String?
    public var communityRating: Double?
    public var criticRating: Double?
    public var genres: [String]
    public var providerIDs: [String: String]
    public var images: ImageTags
    public var dateAdded: Date?
    /// Changes whenever the server saves new metadata for the item.
    public var etag: String?
    public var userData: UserData

    public init(
        id: ItemID, kind: ItemKind, library: ItemID? = nil, placement: Placement = .standalone,
        name: String, sortName: String? = nil, overview: String? = nil, year: Int? = nil,
        premiereDate: Date? = nil, runtime: TimeInterval? = nil, officialRating: String? = nil,
        communityRating: Double? = nil, criticRating: Double? = nil, genres: [String] = [],
        providerIDs: [String: String] = [:], images: ImageTags = .init(), dateAdded: Date? = nil,
        etag: String? = nil, userData: UserData = .init()
    ) {
        self.id = id; self.kind = kind; self.library = library; self.placement = placement
        self.name = name; self.sortName = sortName ?? name; self.overview = overview; self.year = year
        self.premiereDate = premiereDate; self.runtime = runtime; self.officialRating = officialRating
        self.communityRating = communityRating; self.criticRating = criticRating; self.genres = genres
        self.providerIDs = providerIDs; self.images = images; self.dateAdded = dateAdded; self.etag = etag; self.userData = userData
    }

    public var imdbID: String? { providerIDs["Imdb"] ?? providerIDs["imdb"] }
    public var tmdbID: String? { providerIDs["Tmdb"] ?? providerIDs["tmdb"] }
    public var tvdbID: String? { providerIDs["Tvdb"] ?? providerIDs["tvdb"] }

    /// Wide artwork to sit behind a page or a banner: the backdrop, else a thumb.
    public var backdropRef: ImageRef? { images.ref(.backdrop, of: id) ?? images.ref(.thumb, of: id) }
    public var logoRef: ImageRef? { images.ref(.logo, of: id) }

    public var episode: Placement.Episode? {
        if case .episode(let e) = placement { return e }
        return nil
    }
}

extension Array where Element == MediaItem {
    /// What Play on a series starts, given its episodes in broadcast order. The
    /// episode watched most recently, if unfinished; else the first unwatched one
    /// after it; else the one right after it (a rewatch); else the first unwatched
    /// one; else the first. Specials (season 0) are skipped unless there is nothing else.
    public var nextToPlay: MediaItem? {
        let episodes = filter { $0.episode?.season != 0 }
        guard !episodes.isEmpty else { return first }
        let touched = episodes.indices.filter { episodes[$0].userData.played || episodes[$0].userData.isInProgress }
        let anchor = touched.max {
            (episodes[$0].userData.lastPlayed ?? .distantPast, $0) < (episodes[$1].userData.lastPlayed ?? .distantPast, $1)
        }
        guard let anchor else { return episodes.first }
        if episodes[anchor].userData.isInProgress { return episodes[anchor] }
        let after = episodes[(anchor + 1)...]
        return after.first { !$0.userData.played }
            ?? after.first
            ?? episodes.first { !$0.userData.played }
            ?? episodes.first
    }
}
