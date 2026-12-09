import Foundation

/// A signed-in Seerr user: the server plus its `connect.sid` session cookie. The cookie
/// lasts 30 days from sign-in and use does not extend it, so the app stores this and
/// signs in again when a call throws `SeerrError.signedOut`.
public struct SeerrSession: Hashable, Codable, Sendable {
    public var baseURL: URL
    public var cookie: String
    public init(baseURL: URL, cookie: String) { self.baseURL = baseURL; self.cookie = cookie }
}

public struct SeerrUser: Hashable, Sendable {
    public var id: Int
    public var displayName: String
}

public enum SeerrError: Error, Hashable, Sendable {
    /// Wrong username or password, or Seerr refused this Jellyfin user.
    case invalidCredentials
    /// The session cookie expired or was revoked: sign in again.
    case signedOut
    /// This Seerr has no Quick Connect: older than 3.4, set up for Emby, or Jellyfin's
    /// Quick Connect is off. Fall back to the password.
    case quickConnectUnavailable
    /// Everything asked for is already requested or available.
    case alreadyRequested
    /// The user may not request this: no permission, quota used up, or blocklisted.
    case requestRefused
    case http(status: Int)
}

public enum MediaType: String, Hashable, Codable, Sendable {
    case movie, tv
}

/// Where a title or season stands in Seerr: Seerr's `MediaStatus`. A title Seerr has
/// never seen is `.unknown`.
public enum Availability: Hashable, Codable, Sendable {
    case unknown
    /// Requested, waiting for approval.
    case pending
    /// Approved and on its way.
    case processing
    case partiallyAvailable
    case available
    case blocklisted
    /// Was available and got removed; requestable again.
    case deleted
    /// A value newer than this client.
    case unrecognized(Int)

    init(_ raw: Int) {
        self = switch raw {
        case 1: .unknown
        case 2: .pending
        case 3: .processing
        case 4: .partiallyAvailable
        case 5: .available
        case 6: .blocklisted
        case 7: .deleted
        default: .unrecognized(raw)
        }
    }

    /// Whether a request button makes sense. A partly available show can still take
    /// requests for its missing seasons; check each season's own availability.
    public var canRequest: Bool {
        switch self {
        case .unknown, .deleted, .partiallyAvailable: true
        default: false
        }
    }
}

/// Where one request stands: Seerr's `MediaRequestStatus`.
public enum RequestStatus: Hashable, Sendable {
    case pending, approved, declined, failed, completed
    case unrecognized(Int)

    init(_ raw: Int) {
        self = switch raw {
        case 1: .pending
        case 2: .approved
        case 3: .declined
        case 4: .failed
        case 5: .completed
        default: .unrecognized(raw)
        }
    }
}

/// A TMDB image path. The image CDN is public, so the URL needs no key.
public struct TMDBImage: Hashable, Codable, Sendable {
    public var path: String

    /// TMDB's fixed widths, which it serves for every kind of image, scaled up past the upload when need be.
    public enum Size: String, Sendable, CaseIterable {
        case w342, w500, w780, w1280, original

        /// The smallest size at least `pixels` wide; `original` above 1280.
        public static func atLeast(_ pixels: Int) -> Size {
            allCases.first { size in Int(size.rawValue.dropFirst()).map { $0 >= pixels } ?? true } ?? .original
        }
    }

    public func url(_ size: Size) -> URL {
        URL(string: "https://image.tmdb.org/t/p/\(size.rawValue)\(path)")!
    }

    /// The image at the smallest size at least `pixels` wide.
    public func url(width pixels: Int) -> URL { url(.atLeast(pixels)) }
}

/// A movie or show from TMDB, as discover rows and search list it.
public struct DiscoverTitle: Hashable, Codable, Sendable, Identifiable {
    public var tmdbID: Int
    public var mediaType: MediaType
    public var title: String
    public var year: Int?
    public var overview: String
    public var poster: TMDBImage?
    public var backdrop: TMDBImage?
    public var availability: Availability
    /// TMDB's average vote out of 10; nil until someone has voted.
    public var rating: Double? = nil

    /// TMDB ids are unique only within a media type.
    public var id: String { "\(mediaType.rawValue)-\(tmdbID)" }
}

public struct SeasonInfo: Hashable, Sendable {
    public var number: Int
    public var name: String
    public var episodeCount: Int
    public var availability: Availability
}

public struct EpisodeInfo: Hashable, Sendable, Identifiable {
    public var number: Int
    public var name: String
    public var overview: String
    public var still: TMDBImage?
    public var id: Int { number }
}

/// One title with its external ids, and for a show, its seasons (specials left out,
/// since Seerr skips them by default).
public struct TitleDetails: Hashable, Sendable {
    public var summary: DiscoverTitle
    public var imdbID: String?
    public var tvdbID: Int?
    public var seasons: [SeasonInfo]
    /// TMDB's trailers on YouTube and Vimeo, as web pages: trailers first, then teasers.
    public var trailers: [URL] = []
}

public struct Page<Item: Hashable & Sendable>: Hashable, Sendable {
    public var items: [Item]
    public var page: Int
    public var totalPages: Int
    public var nextPage: Int? { page < totalPages ? page + 1 : nil }
}

/// A streaming service, by its TMDB watch-provider id (Seerr's `/watchproviders/movies` lists them).
public struct WatchProvider: Hashable, Codable, Sendable {
    public var id: Int
    public var name: String
    public init(id: Int, name: String) { self.id = id; self.name = name }
}

/// A TMDB list, fetched a page at a time.
public enum DiscoverRow: Hashable, Sendable {
    /// What is trending today; nil mixes movies and shows.
    case trending(MediaType?)
    case popular(MediaType)
    case upcomingMovies
    /// The most popular titles `provider` streams in `region`, an ISO 3166-1 code like "GB".
    case popularOn(MediaType, WatchProvider, region: String)
}
