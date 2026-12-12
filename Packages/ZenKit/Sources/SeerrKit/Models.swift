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
    public var permissions: SeerrPermissions = []
}

/// The bits of Seerr's `Permission` the app acts on. An admin holds every permission.
public struct SeerrPermissions: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let admin = SeerrPermissions(rawValue: 2)
    public static let manageRequests = SeerrPermissions(rawValue: 16)
    public static let requestAdvanced = SeerrPermissions(rawValue: 8192)

    /// May pick a request's server, quality profile and root folder. Seerr ignores those
    /// choices from anyone else and applies its defaults.
    public var canChooseRequestOptions: Bool { !isDisjoint(with: [.admin, .manageRequests, .requestAdvanced]) }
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
            if pixels <= 342 { return .w342 }
            if pixels <= 500 { return .w500 }
            if pixels <= 780 { return .w780 }
            if pixels <= 1280 { return .w1280 }
            return .original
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
    /// TMDB's first genre for the title, by name.
    public var genre: String? = nil
    /// The release (movie) or first air date (show), as TMDB writes it: yyyy-MM-dd.
    public var releaseDate: String? = nil

    /// Out by `date`: released on or before it. A title with no date counts as not out yet.
    /// Zero-formatter integer comparison against `yyyy-MM-dd`.
    public func isReleased(by date: Date = .now) -> Bool {
        guard let releaseDate, releaseDate.count >= 10 else { return false }
        return releaseDate.prefix(10) <= Self.isoDayUTC(date)
    }

    /// Fast UTC `YYYY-MM-DD` via civil-from-days arithmetic (no `Date.FormatStyle` allocation).
    private static func isoDayUTC(_ date: Date) -> String {
        let secs = Int64(floor(date.timeIntervalSince1970))
        let z = (secs >= 0 ? secs / 86400 : (secs - 86399) / 86400) + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = UInt64(z - era * 146097)
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = Int64(yoe) + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = Int(doy - (153 * mp + 2) / 5 + 1)
        let m = Int(mp < 10 ? mp + 3 : mp - 9)
        let year = Int(y + (m <= 2 ? 1 : 0))
        return String(format: "%04d-%02d-%02d", year, m, d)
    }

    /// TMDB ids are unique only within a media type.
    public var id: String { "\(mediaType.rawValue)-\(tmdbID)" }
}

/// TMDB's genres by id, movie and TV lists together; they share the ids they have in common.
/// TMDB keeps these fixed, so they live here instead of costing a request.
enum TMDBGenre {
    static func name(_ id: Int) -> String? { names[id] }

    private static let names: [Int: String] = [
        28: "Action", 12: "Adventure", 16: "Animation", 35: "Comedy", 80: "Crime", 99: "Documentary",
        18: "Drama", 10751: "Family", 14: "Fantasy", 36: "History", 27: "Horror", 10402: "Music",
        9648: "Mystery", 10749: "Romance", 878: "Science Fiction", 10770: "TV Movie", 53: "Thriller",
        10752: "War", 37: "Western", 10759: "Action & Adventure", 10762: "Kids", 10763: "News",
        10764: "Reality", 10765: "Sci-Fi & Fantasy", 10766: "Soap", 10767: "Talk", 10768: "War & Politics",
    ]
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
    public var genres: [String] = []
    /// Age certificates by ISO 3166-1 region, such as "GB": "15".
    public var certificates: [String: String] = [:]
    /// Minutes: a movie's length, or a show's episode length.
    public var runtime: Int?
    /// A show TMDB tags as anime, which Seerr files with Sonarr's anime profile and folder.
    public var isAnime = false
    public var tagline: String?
    /// TMDB's word for where it stands: "Released", "Returning Series", "Ended" and the like.
    public var status: String?
    /// ISO 639-1, such as "en".
    public var originalLanguage: String?
    /// A movie's production companies, or a show's networks.
    public var studios: [String] = []
    /// US dollars; nil where TMDB does not know.
    public var budget: Int?
    public var revenue: Int?
    /// A show's last and next episode dates, as TMDB writes them: yyyy-MM-dd.
    public var lastAirDate: String?
    public var nextAirDate: String?
    public var episodeCount: Int?
    /// Who made it, then who is in it in billing order.
    public var credits: [Credit] = []

    /// The certificate in the first of `regions` that has one.
    public func certificate(in regions: [String]) -> String? {
        regions.lazy.compactMap { certificates[$0] }.first
    }
}

/// A person's part in a title.
public struct Credit: Hashable, Sendable, Identifiable {
    public enum Role: Hashable, Sendable {
        case creator, director, writer
        /// Cast, with the character when TMDB names one.
        case actor(String?)
    }

    public var personID: Int
    public var name: String
    public var role: Role
    public var photo: TMDBImage?

    public var id: String { "\(personID)-\(role)" }
}

/// What critics and audiences scored a title: Rotten Tomatoes, and IMDb for a movie.
public struct TitleRatings: Hashable, Sendable {
    /// Rotten Tomatoes' critics' score, out of 100.
    public var critics: Double?
    /// Rotten Tomatoes' audience score, out of 100.
    public var audience: Double?
    /// IMDb's rating, out of 10.
    public var imdb: Double?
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

/// A Radarr (movies) or Sonarr (shows) that Seerr sends requests to, with the quality profile
/// and root folder Seerr uses when a request names none.
public struct RequestServer: Hashable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    public var is4K: Bool
    public var isDefault: Bool
    public var defaults: Destination
    /// Sonarr's own profile and folder for anime, when it has them.
    public var animeDefaults: Destination?

    public struct Destination: Hashable, Sendable {
        public var profile: Int
        public var rootFolder: String
    }
}

/// One server and what a request to it may choose from.
public struct RequestServerOptions: Hashable, Sendable {
    public var server: RequestServer
    public var profiles: [QualityProfile]
    public var rootFolders: [RootFolder]
}

public struct QualityProfile: Hashable, Sendable, Identifiable {
    public var id: Int
    public var name: String
}

public struct RootFolder: Hashable, Sendable, Identifiable {
    public var path: String
    /// Bytes free on the folder's disk, when the server reports it.
    public var freeSpace: Int64?
    public var id: String { path }
}

/// Which seasons of a show to request.
public enum SeasonSelection: Hashable, Sendable {
    /// Every season, specials aside, that is not already requested or available; Seerr works
    /// out which when the request arrives.
    case all
    case some(Set<Int>)
}

public enum RequestMedia: Hashable, Sendable {
    case movie(tmdbID: Int)
    case show(tmdbID: Int, seasons: SeasonSelection)
}

/// Where a request goes, for a user who may choose: a server, one of its quality profiles and
/// one of its root folders.
public struct RequestDestination: Hashable, Sendable {
    public var server: Int
    public var profile: Int
    public var rootFolder: String
}

/// A request ready to send. With no destination Seerr applies its own defaults.
public struct RequestDraft: Hashable, Sendable {
    public var media: RequestMedia
    public var destination: RequestDestination?

    public init(media: RequestMedia, destination: RequestDestination? = nil) {
        self.media = media
        self.destination = destination
    }
}
