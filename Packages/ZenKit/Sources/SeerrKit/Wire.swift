import Foundation

// Seerr's JSON as it arrives. Property names match the camelCase wire keys. Nothing
// outside this module sees these types; the mapping below turns them into the models.

struct PageDTO: Decodable {
    var page: Int
    var totalPages: Int
    var results: [TitleDTO]

    var titles: Page<DiscoverTitle> {
        Page(items: results.compactMap { item in item.mediaType.flatMap(MediaType.init(rawValue:)).map(item.summary) },
             page: page, totalPages: totalPages)
    }
}

/// A list result or a details response. Lists also carry `person` and `collection`
/// items, which `PageDTO` drops; details responses carry no `mediaType`.
struct TitleDTO: Decodable {
    var id: Int
    var mediaType: String?
    var title: String?
    var name: String?
    var releaseDate: String?
    var firstAirDate: String?
    var overview: String?
    var posterPath: String?
    var backdropPath: String?
    var voteAverage: Double?
    var voteCount: Int?
    var mediaInfo: MediaInfoDTO?
    /// Lists name genres by id.
    var genreIds: [Int]?

    // Details only.
    var genres: [GenreDTO]?
    var imdbId: String?
    var externalIds: ExternalIdsDTO?
    var seasons: [SeasonDTO]?
    var relatedVideos: [VideoDTO]?
    var runtime: Int?
    var episodeRunTime: [Int]?
    /// A movie's certificates.
    var releases: ReleasesDTO?
    /// A show's certificates.
    var contentRatings: ContentRatingsDTO?
    var keywords: [KeywordDTO]?
    var tagline: String?
    var status: String?
    var originalLanguage: String?
    var productionCompanies: [NameDTO]?
    var networks: [NameDTO]?
    var budget: Int?
    var revenue: Int?
    var lastAirDate: String?
    var nextEpisodeToAir: EpisodeAirDTO?
    var numberOfEpisodes: Int?
    var createdBy: [CreatorDTO]?
    var credits: CreditsDTO?

    struct GenreDTO: Decodable {
        var name: String?
    }

    struct KeywordDTO: Decodable {
        var id: Int
    }

    struct NameDTO: Decodable {
        var name: String?
    }

    struct EpisodeAirDTO: Decodable {
        var airDate: String?
    }

    /// TMDB's own snake case, unlike the rest of the response.
    struct CreatorDTO: Decodable {
        var id: Int
        var name: String?
        var profile_path: String?
    }

    struct CreditsDTO: Decodable {
        var cast: [Person]?
        var crew: [Person]?

        struct Person: Decodable {
            var id: Int
            var name: String?
            var character: String?
            var job: String?
            var profilePath: String?
        }
    }

    /// Crew jobs the title page names, in the order it names them.
    static let crewRoles: [(job: String, role: Credit.Role)] = [("Director", .director), ("Screenplay", .writer), ("Writer", .writer)]
    /// The billed cast the title page shows, at most.
    static let castLimit = 20

    /// TMDB's "anime" keyword, which Seerr checks to file a show as anime.
    static let animeKeyword = 210024

    func summary(as type: MediaType) -> DiscoverTitle {
        let date = type == .movie ? releaseDate : firstAirDate
        return DiscoverTitle(
            tmdbID: id, mediaType: type, title: (type == .movie ? title : name) ?? "", year: date.flatMap { Int($0.prefix(4)) },
            overview: overview ?? "",
            poster: posterPath.map(TMDBImage.init(path:)), backdrop: backdropPath.map(TMDBImage.init(path:)),
            availability: mediaInfo.map { Availability($0.status) } ?? .unknown,
            rating: (voteCount ?? 0) > 0 ? voteAverage : nil,
            genre: genres?.first?.name ?? genreIds?.lazy.compactMap(TMDBGenre.name).first,
            releaseDate: date
        )
    }

    func details(as type: MediaType) -> TitleDetails {
        let seasons = type == .tv ? (seasons ?? []).filter { $0.seasonNumber > 0 } : []
        return TitleDetails(
            summary: summary(as: type), imdbID: imdbId ?? externalIds?.imdbId, tvdbID: externalIds?.tvdbId,
            seasons: seasons.map {
                SeasonInfo(
                    number: $0.seasonNumber, name: $0.name ?? "Season \($0.seasonNumber)", episodeCount: $0.episodeCount ?? 0,
                    availability: mediaInfo?.availability(ofSeason: $0.seasonNumber) ?? .unknown
                )
            },
            trailers: ["Trailer", "Teaser"].flatMap { type in (relatedVideos ?? []).filter { $0.type == type }.compactMap(\.page) },
            genres: (genres ?? []).compactMap(\.name),
            certificates: (type == .movie ? releases?.certificates : contentRatings?.certificates) ?? [:],
            runtime: type == .movie ? runtime : episodeRunTime?.first,
            isAnime: type == .tv && (keywords ?? []).contains { $0.id == Self.animeKeyword },
            tagline: tagline.flatMap { $0.isEmpty ? nil : $0 },
            status: status,
            originalLanguage: originalLanguage,
            studios: ((type == .movie ? productionCompanies : networks) ?? []).compactMap(\.name),
            budget: budget.flatMap { $0 > 0 ? $0 : nil },
            revenue: revenue.flatMap { $0 > 0 ? $0 : nil },
            lastAirDate: type == .tv ? lastAirDate : nil,
            nextAirDate: nextEpisodeToAir?.airDate,
            episodeCount: numberOfEpisodes,
            credits: people
        )
    }

    /// A show's creators or a movie's directors and writers, each person once, then the cast.
    private var people: [Credit] {
        var seen = Set<Int>()
        var makers: [Credit] = []
        for creator in createdBy ?? [] {
            if let name = creator.name, seen.insert(creator.id).inserted {
                makers.append(Credit(personID: creator.id, name: name, role: .creator, photo: creator.profile_path.map(TMDBImage.init(path:))))
            }
        }
        if let crew = credits?.crew {
            for (job, role) in Self.crewRoles {
                for person in crew where person.job == job {
                    if let name = person.name, seen.insert(person.id).inserted {
                        makers.append(Credit(personID: person.id, name: name, role: role, photo: person.profilePath.map(TMDBImage.init(path:))))
                    }
                }
            }
        }
        let cast = (credits?.cast ?? []).prefix(Self.castLimit).compactMap { person in
            person.name.map { name in
                let character = person.character.flatMap { $0.isEmpty ? nil : $0 }
                return Credit(personID: person.id, name: name, role: .actor(character), photo: person.profilePath.map(TMDBImage.init(path:)))
            }
        }
        return makers + cast
    }
}

/// TMDB's release dates by region; the nested keys are TMDB's own snake case. Every field is
/// optional so an odd entry costs only its certificate, not the whole details page.
struct ReleasesDTO: Decodable {
    var results: [Region]?

    struct Region: Decodable {
        var iso_3166_1: String?
        var release_dates: [Release]?
    }

    struct Release: Decodable {
        var certification: String?
    }

    /// Each region's first release that names a certificate.
    var certificates: [String: String] {
        certificatesByRegion((results ?? []).map { region in
            (region.iso_3166_1, (region.release_dates ?? []).lazy.compactMap(\.certification).first { !$0.isEmpty })
        })
    }
}

struct ContentRatingsDTO: Decodable {
    var results: [Region]?

    struct Region: Decodable {
        var iso_3166_1: String?
        var rating: String?
    }

    var certificates: [String: String] {
        certificatesByRegion((results ?? []).map { ($0.iso_3166_1, $0.rating) })
    }
}

/// The first non-empty certificate named for each region.
private func certificatesByRegion(_ entries: [(region: String?, certificate: String?)]) -> [String: String] {
    var certificates: [String: String] = [:]
    for case let (region?, certificate?) in entries where !certificate.isEmpty && certificates[region] == nil {
        certificates[region] = certificate
    }
    return certificates
}

/// `/movie/{id}/ratingscombined`: a source that does not know the title is left out.
struct RatingsDTO: Decodable {
    var rt: RottenTomatoes?
    var imdb: IMDb?

    var ratings: TitleRatings {
        TitleRatings(critics: rt?.criticsScore, audience: rt?.audienceScore, imdb: imdb?.criticsScore)
    }

    /// Also the whole answer of `/tv/{id}/ratings`.
    struct RottenTomatoes: Decodable {
        var criticsScore: Double?
        var audienceScore: Double?

        var ratings: TitleRatings { TitleRatings(critics: criticsScore, audience: audienceScore) }
    }

    /// IMDb's rating out of 10, which Seerr calls `criticsScore`.
    struct IMDb: Decodable {
        var criticsScore: Double?
    }
}

/// One of TMDB's videos for a title. Seerr sends `url` only for YouTube.
struct VideoDTO: Decodable {
    var site: String?
    var key: String?
    var type: String?
    var url: String?

    var page: URL? {
        guard let key else { return nil }
        return switch site {
        case "YouTube": URL(string: url ?? "https://www.youtube.com/watch?v=\(key)")
        case "Vimeo": URL(string: "https://vimeo.com/\(key)")
        default: nil
        }
    }
}

struct ExternalIdsDTO: Decodable {
    var imdbId: String?
    var tvdbId: Int?
}

struct SeasonDTO: Decodable {
    var seasonNumber: Int
    var name: String?
    var episodeCount: Int?
}

struct SeasonDetailsDTO: Decodable {
    var episodes: [EpisodeDTO]
}

struct EpisodeDTO: Decodable {
    var episodeNumber: Int
    var name: String?
    var overview: String?
    /// Seerr sends a whole `original`-size URL here, unlike every other image field.
    var stillPath: String?

    var episode: EpisodeInfo {
        EpisodeInfo(
            number: episodeNumber, name: name ?? "Episode \(episodeNumber)", overview: overview ?? "",
            still: stillPath.flatMap { URL(string: $0)?.lastPathComponent }.map { TMDBImage(path: "/" + $0) }
        )
    }
}

struct MediaInfoDTO: Decodable {
    var status: Int
    var seasons: [SeasonStatusDTO]?
    var requests: [RequestDTO]?

    /// Seerr records a season's own status only once a download service reports on it.
    /// Until then, an open request for the season is what says it is on its way.
    func availability(ofSeason number: Int) -> Availability {
        if let season = seasons?.first(where: { $0.seasonNumber == number }), season.status != 1 {
            return Availability(season.status)
        }
        for request in requests ?? [] where request.seasons?.contains(where: { $0.seasonNumber == number }) == true {
            switch RequestStatus(request.status) {
            case .pending: return .pending
            case .approved: return .processing
            default: continue
            }
        }
        return .unknown
    }
}

struct SeasonStatusDTO: Decodable {
    var seasonNumber: Int
    var status: Int
}

struct RequestDTO: Decodable {
    var status: Int
    var seasons: [SeasonStatusDTO]?
}

struct UserDTO: Decodable {
    var id: Int
    var displayName: String?
    var jellyfinUsername: String?
    var permissions: Int?

    var user: SeerrUser {
        SeerrUser(id: id, displayName: displayName ?? jellyfinUsername ?? "", permissions: SeerrPermissions(rawValue: permissions ?? 0))
    }
}

/// A server as `/service/radarr` and `/service/sonarr` list it. The anime fields are Sonarr's.
struct ServerDTO: Decodable {
    var id: Int
    var name: String
    var is4k: Bool
    var isDefault: Bool
    var activeProfileId: Int
    var activeDirectory: String
    var activeAnimeProfileId: Int?
    var activeAnimeDirectory: String?

    var server: RequestServer {
        RequestServer(
            id: id, name: name, is4K: is4k, isDefault: isDefault,
            defaults: .init(profile: activeProfileId, rootFolder: activeDirectory),
            animeDefaults: activeAnimeProfileId.flatMap { profile in
                activeAnimeDirectory.map { .init(profile: profile, rootFolder: $0) }
            }
        )
    }
}

/// `/service/{radarr|sonarr}/{id}`: the server again, with what its service offers.
struct ServerOptionsDTO: Decodable {
    var server: ServerDTO
    var profiles: [Profile]
    var rootFolders: [Folder]

    struct Profile: Decodable {
        var id: Int
        var name: String
    }

    struct Folder: Decodable {
        var path: String?
        var freeSpace: Int64?
    }

    var options: RequestServerOptions {
        RequestServerOptions(
            server: server.server,
            profiles: profiles.map { QualityProfile(id: $0.id, name: $0.name) },
            rootFolders: rootFolders.compactMap { folder in folder.path.map { RootFolder(path: $0, freeSpace: folder.freeSpace) } }
        )
    }
}

struct QuickConnectDTO: Decodable {
    var code: String
    var secret: String
}

struct QuickConnectCheckDTO: Decodable {
    var authenticated: Bool
}

struct PasswordSignInDTO: Encodable {
    var username: String
    var password: String
}

struct SecretDTO: Encodable {
    var secret: String
}

/// `POST /request`. Seerr reads `seasons` as a list of numbers or the string "all", and the
/// destination fields only from users allowed to choose them.
struct RequestBodyDTO: Encodable {
    var mediaType: String
    var mediaId: Int
    var seasons: Seasons?
    var serverId: Int?
    var profileId: Int?
    var rootFolder: String?

    enum Seasons: Encodable {
        case all
        case some([Int])

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .all: try container.encode("all")
            case .some(let numbers): try container.encode(numbers)
            }
        }
    }

    init(_ draft: RequestDraft) {
        switch draft.media {
        case .movie(let id):
            (mediaType, mediaId) = (MediaType.movie.rawValue, id)
        case .show(let id, let selection):
            (mediaType, mediaId) = (MediaType.tv.rawValue, id)
            seasons = switch selection {
            case .all: .all
            case .some(let numbers): .some(numbers.sorted())
            }
        }
        serverId = draft.destination?.server
        profileId = draft.destination?.profile
        rootFolder = draft.destination?.rootFolder
    }
}
