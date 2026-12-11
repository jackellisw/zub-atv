import Foundation
import Synchronization
import ZenCache
import ZenCore

struct FakeError: Error {}

/// An in-memory server that behaves like Jellyfin for sync: a metadata edit
/// gives the item a new etag, a watched-state edit does not, and `items(_:)`
/// returns rows without their library, as `/Items?ids=` does.
final class FakeServer: MediaServer {
    struct State {
        var libraries: [Library] = []
        var items: [ItemID: MediaItem] = [:]
        var saves = 0
        var pageSize = 100
        /// Ends the next full pull with an error after this many pages.
        var failAfterPages: Int?
        /// Fails the next `items(_:)` call.
        var failNextFetch = false
        var fullPulls = 0
        /// Every id asked for through `items(_:)`, in order.
        var fetched: [ItemID] = []
        /// The JPEG quality image URLs ask for.
        var imageQuality = 90
        /// Theme songs kept with items, and how often they were looked up.
        var themes: [ItemID: URL] = [:]
        var themeLookups = 0
    }

    let state = Mutex(State())
    let account = Account(
        kind: .jellyfin, server: "srv", serverName: "Fake", baseURL: URL(string: "https://fake.test")!,
        user: "u", userName: "U", token: "t"
    )

    init(libraries: [Library] = [], items: [MediaItem] = []) {
        state.withLock { $0.libraries = libraries }
        put(items)
    }

    /// Saves new metadata: each item gets a fresh etag.
    func put(_ items: [MediaItem]) {
        state.withLock { s in
            for var item in items {
                s.saves += 1
                item.etag = "etag-\(s.saves)"
                s.items[item.id] = item
            }
        }
    }

    /// Changes watched state only; the etag stays.
    func setUserData(_ userData: UserData, for id: ItemID) {
        state.withLock { $0.items[id]?.userData = userData }
    }

    func remove(_ ids: [ItemID]) {
        state.withLock { s in for id in ids { s.items[id] = nil } }
    }

    func items(in library: Library) -> [MediaItem] {
        state.withLock { $0.items.values.filter { $0.library == library.id } }
    }

    var fullPulls: Int { state.withLock { $0.fullPulls } }
    var fetched: [ItemID] { state.withLock { $0.fetched } }

    func libraries() async throws -> [Library] { state.withLock { $0.libraries } }

    func allItems(in library: Library) -> AsyncThrowingStream<[MediaItem], Error> {
        let (pages, failAfter) = state.withLock { s in
            s.fullPulls += 1
            let items = s.items.values.filter { $0.library == library.id }.sorted { $0.id.rawValue < $1.id.rawValue }
            let pages = stride(from: 0, to: items.count, by: s.pageSize).map { Array(items[$0..<min($0 + s.pageSize, items.count)]) }
            defer { s.failAfterPages = nil }
            return (pages, s.failAfterPages)
        }
        return AsyncThrowingStream { continuation in
            for (n, page) in pages.enumerated() {
                if n == failAfter { return continuation.finish(throwing: FakeError()) }
                continuation.yield(page)
            }
            continuation.finish()
        }
    }

    func fingerprints(in library: Library) async throws -> [ItemFingerprint] {
        items(in: library).map { ItemFingerprint(id: $0.id, etag: $0.etag, userData: $0.userData) }
    }

    func items(_ ids: [ItemID]) async throws -> [MediaItem] {
        try state.withLock { s in
            if s.failNextFetch { s.failNextFetch = false; throw FakeError() }
            s.fetched += ids
            return ids.compactMap { s.items[$0] }.map { var item = $0; item.library = nil; return item }
        }
    }

    func imageURL(_ ref: ImageRef, maxWidth: Int) -> URL {
        let quality = state.withLock { $0.imageQuality }
        return URL(string: "https://fake.test/Items/\(ref.item)/Images/\(ref.kind.rawValue)?tag=\(ref.tag)&maxWidth=\(maxWidth)&quality=\(quality)")!
    }

    func continueWatching() async throws -> [MediaItem] { throw FakeError() }
    func nextUp() async throws -> [MediaItem] { throw FakeError() }
    func children(of item: ItemID) async throws -> [MediaItem] { throw FakeError() }
    func details(for item: ItemID, media: ItemID?) async throws -> ItemDetails { throw FakeError() }
    func similar(to item: ItemID) async throws -> [MediaItem] { throw FakeError() }
    func titles(featuring person: ItemID) async throws -> [MediaItem] { throw FakeError() }
    func localTrailers(of item: ItemID) async throws -> [ItemID] { throw FakeError() }
    func themeSong(of item: ItemID) async throws -> URL? {
        state.withLock { s in
            s.themeLookups += 1
            return s.themes[item]
        }
    }
    func playbackSource(for item: ItemID) async throws -> PlaybackSource { throw FakeError() }
    func report(_ event: PlaybackEvent, for origin: PlaybackOrigin) async throws { throw FakeError() }
    func setPlayed(_ played: Bool, item: ItemID) async throws { throw FakeError() }
    func signOut() async throws {}
}

let movies = Library(id: "lib-movies", name: "Movies", kind: .movies)
let shows = Library(id: "lib-shows", name: "Shows", kind: .shows)

func date(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day) * 86_400) }

func movie(_ id: ItemID, _ name: String, sortName: String? = nil, added: Int = 0, userData: UserData = .init()) -> MediaItem {
    MediaItem(id: id, kind: .movie, library: movies.id, name: name, sortName: sortName, dateAdded: date(added), userData: userData)
}

func series(_ id: ItemID, _ name: String, added: Int = 0) -> MediaItem {
    MediaItem(id: id, kind: .series, library: shows.id, name: name, dateAdded: date(added))
}

func season(_ id: ItemID, of series: ItemID, _ number: Int?) -> MediaItem {
    MediaItem(id: id, kind: .season, library: shows.id, placement: .season(seriesID: series, number: number),
              name: number.map { "Season \($0)" } ?? "Specials")
}

func episode(
    _ id: ItemID, _ name: String, series: ItemID, seriesName: String, season: ItemID?, seasonNumber: Int?, number: Int?,
    added: Int = 0, userData: UserData = .init()
) -> MediaItem {
    MediaItem(
        id: id, kind: .episode, library: shows.id,
        placement: .episode(.init(seriesID: series, seriesName: seriesName, seasonID: season, season: seasonNumber, number: number)),
        name: name, dateAdded: date(added), userData: userData
    )
}

func temporaryCache() -> CacheDirectory {
    CacheDirectory(account: AccountKey(server: "srv", user: "u"), caches: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
}

/// A small library: four movies and one show with two seasons.
func sampleItems() -> [MediaItem] {
    [
        movie("m1", "The Matrix", sortName: "matrix", added: 3),
        movie("m2", "Amélie", added: 1),
        movie("m3", "blade runner", added: 4),
        movie("m4", "Zodiac", added: 2),
        series("s1", "Breaking Bad", added: 5),
        season("s1-1", of: "s1", 1),
        season("s1-2", of: "s1", 2),
        episode("e1", "Pilot", series: "s1", seriesName: "Breaking Bad", season: "s1-1", seasonNumber: 1, number: 1, added: 5),
        episode("e2", "Cat's in the Bag", series: "s1", seriesName: "Breaking Bad", season: "s1-1", seasonNumber: 1, number: 2, added: 6),
        episode("e3", "Seven Thirty-Seven", series: "s1", seriesName: "Breaking Bad", season: "s1-2", seasonNumber: 2, number: 1, added: 7),
    ]
}
