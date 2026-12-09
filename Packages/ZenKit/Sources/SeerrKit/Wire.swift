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

    struct GenreDTO: Decodable {
        var name: String?
    }

    func summary(as type: MediaType) -> DiscoverTitle {
        let date = type == .movie ? releaseDate : firstAirDate
        return DiscoverTitle(
            tmdbID: id, mediaType: type, title: (type == .movie ? title : name) ?? "", year: date.flatMap { Int($0.prefix(4)) },
            overview: overview ?? "",
            poster: posterPath.map(TMDBImage.init(path:)), backdrop: backdropPath.map(TMDBImage.init(path:)),
            availability: mediaInfo.map { Availability($0.status) } ?? .unknown,
            rating: (voteCount ?? 0) > 0 ? voteAverage : nil,
            genre: genres?.first?.name ?? genreIds?.lazy.compactMap(TMDBGenre.name).first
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
            trailers: ["Trailer", "Teaser"].flatMap { type in (relatedVideos ?? []).filter { $0.type == type }.compactMap(\.page) }
        )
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

    var user: SeerrUser { SeerrUser(id: id, displayName: displayName ?? jellyfinUsername ?? "") }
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

struct RequestBodyDTO: Encodable {
    var mediaType: String
    var mediaId: Int
    var seasons: [Int]?
}
