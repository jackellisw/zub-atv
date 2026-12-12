import AddonKit
import Foundation
import SeerrKit
import ZenCache
import ZenCore

// Where TMDB titles from Seerr meet the server's library and the addons. The brief's rule:
// a title on the server shows only the server copy, and addon streams appear only for
// titles the server lacks. "On the server" comes from the local cache by TMDB id, because
// Seerr's own availability flag waits for its next scheduled scan.

extension DiscoverTitle {
    /// The key the server's copy of this title carries.
    public var tmdbKey: TMDBKey {
        TMDBKey(kind: mediaType == .movie ? .movie : .series, id: tmdbID)
    }
}

/// What a poster or a title page says about a TMDB title.
public enum TitleBadge: Hashable, Codable, Sendable {
    case onServer, requested, processing, partlyAvailable, available

    /// Seerr's status, for a title the server does not have.
    public init?(_ availability: Availability) {
        switch availability {
        case .pending: self = .requested
        case .processing: self = .processing
        case .partiallyAvailable: self = .partlyAvailable
        case .available: self = .available
        case .unknown, .deleted, .blocklisted, .unrecognized: return nil
        }
    }

    /// The server's copy wins over whatever Seerr says.
    public init?(_ title: DiscoverTitle, onServer: [TMDBKey: ItemID]) {
        if onServer[title.tmdbKey] != nil { self = .onServer } else { self.init(title.availability) }
    }

    public var label: String {
        switch self {
        case .onServer: "In Library"
        case .requested: "Requested"
        case .processing: "Processing"
        case .partlyAvailable: "Partly Available"
        case .available: "Available"
        }
    }
}

/// One search, as the Search tab shows it.
public struct SearchResults: Equatable, Sendable {
    /// "In your library", best match first. An episode is left out when its show is listed.
    public var library: [MediaItem]
    /// "Not in your library": TMDB titles the server does not have, in TMDB's order.
    public var elsewhere: [DiscoverTitle]

    public init(library: [MediaItem] = [], tmdb: [DiscoverTitle] = [], onServer: [TMDBKey: ItemID] = [:]) {
        let shows = Set(library.filter { $0.kind == .series }.map(\.id))
        self.library = library.filter { item in item.episode.map { !shows.contains($0.seriesID) } ?? true }
        elsewhere = tmdb.filter { onServer[$0.tmdbKey] == nil }
    }

    public var isEmpty: Bool { library.isEmpty && elsewhere.isEmpty }
}

/// A discover row's titles so far and the page to ask for next. TMDB lists shift between
/// requests, so a title already shown is not added twice.
public struct RowPages: Equatable, Sendable {
    public private(set) var titles: [DiscoverTitle] = []
    /// Nil once the last page is in.
    public private(set) var nextPage: Int? = 1
    private var seenIDs: Set<String> = []

    public init() {}

    public mutating func append(_ page: Page<DiscoverTitle>) {
        seenIDs.reserveCapacity(seenIDs.count + page.items.count)
        for item in page.items where seenIDs.insert(item.id).inserted {
            titles.append(item)
        }
        nextPage = page.nextPage
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.nextPage == rhs.nextPage && lhs.titles == rhs.titles
    }
}

/// An episode by season and number, the way Seerr and Stremio addons count them.
public struct EpisodeRef: Hashable, Sendable {
    public var season: Int
    public var episode: Int
    public init(season: Int, episode: Int) { self.season = season; self.episode = episode }

    public func content(imdb: String) -> ContentID { .episode(imdb: imdb, season: season, episode: episode) }

    /// "S1 E2".
    public var label: String { "S\(season) E\(episode)" }
}

extension Array where Element == SeasonInfo {
    /// The next episode in the same season, else the first of the next season that has any.
    public func episode(after ref: EpisodeRef) -> EpisodeRef? {
        if let season = first(where: { $0.number == ref.season }), ref.episode < season.episodeCount {
            return EpisodeRef(season: ref.season, episode: ref.episode + 1)
        }
        return filter { $0.number > ref.season && $0.episodeCount > 0 }
            .min { $0.number < $1.number }
            .map { EpisodeRef(season: $0.number, episode: 1) }
    }

    public var firstEpisode: EpisodeRef? {
        first { $0.episodeCount > 0 }.map { EpisodeRef(season: $0.number, episode: 1) }
    }
}

extension AddonProgressStore {
    /// Seconds into `content` to start at: where it was left, or the start once watched.
    public func resumePosition(for content: ContentID) -> TimeInterval {
        progress(for: content)?.position ?? 0
    }

    /// The episode of the show `imdb` that Play offers: the one played last unless it was
    /// finished, then the one after it; the first episode when none was played or the last
    /// one played was the show's final episode.
    public func episodeToPlay(imdb: String, seasons: [SeasonInfo]) -> EpisodeRef? {
        let last = recent.lazy.compactMap { entry -> (EpisodeRef, AddonProgress)? in
            guard case .episode(imdb, let season, let episode) = entry.content else { return nil }
            return (EpisodeRef(season: season, episode: episode), entry.progress)
        }.first
        guard let (ref, progress) = last else { return seasons.firstEpisode }
        guard progress.watched, !progress.isInProgress else { return ref }
        return seasons.episode(after: ref) ?? seasons.firstEpisode
    }
}
