import AddonKit
import Foundation
import Synchronization
import Testing
import ZenCache
import ZenCore
@testable import SeerrKit
@testable import ZenDiscover

private func title(_ type: MediaType, _ tmdb: Int, _ name: String = "", _ availability: Availability = .unknown) -> DiscoverTitle {
    DiscoverTitle(tmdbID: tmdb, mediaType: type, title: name, year: nil, overview: "", poster: nil, backdrop: nil, availability: availability)
}

/// The Matrix (TMDB movie 603) and Breaking Bad (TMDB show 1396) are on the server.
private let onServer: [TMDBKey: ItemID] = [
    TMDBKey(kind: .movie, id: 603): "jf-matrix",
    TMDBKey(kind: .series, id: 1396): "jf-breaking-bad",
]

// MARK: On the server

@Test func onTheServerMeansTheSameTMDBIdAndKind() {
    #expect(onServer[title(.movie, 603).tmdbKey] == "jf-matrix")
    #expect(onServer[title(.tv, 1396).tmdbKey] == "jf-breaking-bad")
    // TMDB numbers movies and shows separately: show 603 is a different title.
    #expect(onServer[title(.tv, 603).tmdbKey] == nil)
    #expect(onServer[title(.movie, 10378).tmdbKey] == nil)
}

@Test func theServerDecidesTheBadgeNotSeerr() {
    // Seerr has not scanned yet and thinks The Matrix is unknown; the cache knows better.
    #expect(TitleBadge(title(.movie, 603, "", .unknown), onServer: onServer) == .onServer)
    // Seerr says available, but the server does not have it: show Seerr's word, not "In Library".
    #expect(TitleBadge(title(.movie, 10378, "", .available), onServer: onServer) == .available)
    #expect(TitleBadge(title(.movie, 10378, "", .pending), onServer: onServer) == .requested)
    #expect(TitleBadge(title(.movie, 10378, "", .processing), onServer: onServer) == .processing)
    #expect(TitleBadge(title(.tv, 1, "", .partiallyAvailable), onServer: onServer) == .partlyAvailable)
    #expect(TitleBadge(title(.movie, 10378, "", .unknown), onServer: onServer) == nil)
    #expect(TitleBadge(title(.movie, 10378, "", .deleted), onServer: onServer) == nil)
}

// MARK: Search

@Test func searchKeepsTheLibraryAndDropsTMDBTitlesTheServerHas() {
    let movie = MediaItem(id: "jf-matrix", kind: .movie, name: "The Matrix")
    let show = MediaItem(id: "jf-test-show", kind: .series, name: "Test Show")
    let showEpisode = MediaItem(
        id: "jf-pilot", kind: .episode,
        placement: .episode(.init(seriesID: "jf-test-show", seriesName: "Test Show", seasonID: nil, season: 1, number: 1)),
        name: "Test Pilot"
    )
    let otherEpisode = MediaItem(
        id: "jf-other", kind: .episode,
        placement: .episode(.init(seriesID: "jf-other-show", seriesName: "Other Show", seasonID: nil, season: 1, number: 2)),
        name: "A Test Episode"
    )
    let tmdb = [
        title(.movie, 603, "The Matrix"),
        title(.movie, 10378, "Big Buck Bunny"),
        title(.tv, 603, "A show numbered like The Matrix"),
        title(.tv, 1396, "Breaking Bad"),
    ]

    let results = SearchResults(library: [movie, show, showEpisode, otherEpisode], tmdb: tmdb, onServer: onServer)

    #expect(results.library.map(\.id) == ["jf-matrix", "jf-test-show", "jf-other"])
    #expect(results.elsewhere.map(\.title) == ["Big Buck Bunny", "A show numbered like The Matrix"])
    #expect(!results.isEmpty)
    #expect(SearchResults(library: [], tmdb: [title(.movie, 603)], onServer: onServer).isEmpty)
}

// MARK: Discover rows

@Test func rowPagesAddEachTitleOnceAndStopAfterTheLastPage() {
    var row = RowPages()
    #expect(row.nextPage == 1)
    row.append(Page(items: [title(.movie, 1), title(.tv, 1)], page: 1, totalPages: 2))
    #expect(row.nextPage == 2)
    // Trending shifted between requests: movie 1 comes again.
    row.append(Page(items: [title(.movie, 1), title(.movie, 2)], page: 2, totalPages: 2))
    #expect(row.titles.map(\.id) == ["movie-1", "tv-1", "movie-2"])
    #expect(row.nextPage == nil)
}

// MARK: Addon resume

private final class MemoryStore: KeyValueStore {
    private let values = Mutex<[String: Data]>([:])
    func data(forKey key: String) -> Data? { values.withLock { $0[key] } }
    func setData(_ data: Data, forKey key: String) { values.withLock { $0[key] = data } }
}

private let seasons = [
    SeasonInfo(number: 1, name: "Season 1", episodeCount: 3, availability: .unknown),
    SeasonInfo(number: 2, name: "Season 2", episodeCount: 0, availability: .unknown),
    SeasonInfo(number: 3, name: "Season 3", episodeCount: 2, availability: .unknown),
]

private func at(_ minute: Int) -> Date { Date(timeIntervalSince1970: Double(minute) * 60) }

@Test func aMovieResumesWhereItWasLeftAndRestartsOnceWatched() {
    let store = AddonProgressStore(backing: MemoryStore())
    let movie = ContentID.movie(imdb: "tt1254207")
    #expect(store.resumePosition(for: movie) == 0)
    store.record(position: 300, duration: 600, for: movie)
    #expect(store.resumePosition(for: movie) == 300)
    store.record(position: 590, duration: 600, for: movie)
    #expect(store.resumePosition(for: movie) == 0)
}

@Test func playOffersTheFirstEpisodeOfANewShow() {
    let store = AddonProgressStore(backing: MemoryStore())
    // Another show's progress does not count.
    store.record(position: 100, duration: 1000, for: .episode(imdb: "tt-other", season: 3, episode: 2), at: at(1))
    #expect(store.episodeToPlay(imdb: "tt-show", seasons: seasons) == EpisodeRef(season: 1, episode: 1))
}

@Test func playOffersTheEpisodeLeftUnfinished() {
    let store = AddonProgressStore(backing: MemoryStore())
    store.record(position: 990, duration: 1000, for: .episode(imdb: "tt-show", season: 1, episode: 1), at: at(1))
    store.record(position: 200, duration: 1000, for: .episode(imdb: "tt-show", season: 1, episode: 2), at: at(2))
    #expect(store.episodeToPlay(imdb: "tt-show", seasons: seasons) == EpisodeRef(season: 1, episode: 2))
    #expect(store.resumePosition(for: .episode(imdb: "tt-show", season: 1, episode: 2)) == 200)
}

@Test func afterAFinishedEpisodePlayOffersTheNextOne() {
    let store = AddonProgressStore(backing: MemoryStore())
    store.record(position: 990, duration: 1000, for: .episode(imdb: "tt-show", season: 1, episode: 2), at: at(1))
    #expect(store.episodeToPlay(imdb: "tt-show", seasons: seasons) == EpisodeRef(season: 1, episode: 3))

    // The end of a season moves to the next season that has episodes (season 2 has none listed).
    store.record(position: 990, duration: 1000, for: .episode(imdb: "tt-show", season: 1, episode: 3), at: at(2))
    #expect(store.episodeToPlay(imdb: "tt-show", seasons: seasons) == EpisodeRef(season: 3, episode: 1))

    // After the final episode, back to the start.
    store.record(position: 990, duration: 1000, for: .episode(imdb: "tt-show", season: 3, episode: 2), at: at(3))
    #expect(store.episodeToPlay(imdb: "tt-show", seasons: seasons) == EpisodeRef(season: 1, episode: 1))
}

@Test func episodesAreAskedForWithStremioIDs() {
    #expect(EpisodeRef(season: 1, episode: 2).content(imdb: "tt0903747").stremioID == "tt0903747:1:2")
    #expect(EpisodeRef(season: 1, episode: 2).label == "S1 E2")
}
