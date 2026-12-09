import Foundation
import Testing
import ZenCache
import ZenCore

private func store(with items: [MediaItem]) async throws -> LibraryStore {
    let store = try LibraryStore(directory: temporaryCache())
    try await store.upsert(items)
    return store
}

private func ids(_ items: [MediaItem]) -> [ItemID] { items.map(\.id) }

@Test func libraryItemsSortByNameIgnoringCase() async throws {
    let store = try await store(with: sampleItems())
    #expect(ids(try store.fetch(.items(in: movies, sortedBy: .name))) == ["m2", "m3", "m1", "m4"])
    #expect(ids(try store.fetch(.items(in: shows, sortedBy: .name))) == ["s1"])
}

@Test func libraryItemsSortByDateAddedNewestFirst() async throws {
    let store = try await store(with: sampleItems())
    #expect(ids(try store.fetch(.items(in: movies, sortedBy: .dateAdded))) == ["m3", "m1", "m4", "m2"])
}

@Test func libraryItemsPage() async throws {
    let store = try await store(with: sampleItems())
    #expect(ids(try store.fetch(.items(in: movies, sortedBy: .name, page: 1..<3))) == ["m3", "m1"])
    #expect(ids(try store.fetch(.items(in: movies, sortedBy: .name, page: 3..<10))) == ["m4"])
}

@Test func recentlyAddedListsMoviesAndEpisodesNewestFirst() async throws {
    let store = try await store(with: sampleItems())
    #expect(ids(try store.fetch(.recentlyAdded(limit: 4))) == ["e3", "e2", "e1", "m3"])
}

@Test func continueWatchingListsUnfinishedByLastPlayed() async throws {
    let items = [
        movie("a", "A", userData: UserData(position: 60, lastPlayed: date(1))),
        movie("b", "B", userData: UserData(played: true, position: 60, lastPlayed: date(9))),
        movie("c", "C", userData: UserData(position: 0, lastPlayed: date(8))),
        episode("d", "D", series: "s", seriesName: "S", season: nil, seasonNumber: nil, number: 1,
                userData: UserData(position: 30, lastPlayed: date(5))),
    ]
    let store = try await store(with: items)
    #expect(ids(try store.fetch(.continueWatching(limit: 10))) == ["d", "a"])
    // A library's own page lists only its items.
    #expect(ids(try store.fetch(.continueWatching(in: movies.id, limit: 10))) == ["a"])
    #expect(ids(try store.fetch(.continueWatching(in: shows.id, limit: 10))) == ["d"])
}

@Test func recentlyAddedInOneLibraryLeavesTheOthersOut() async throws {
    let store = try await store(with: sampleItems())
    #expect(ids(try store.fetch(.recentlyAdded(in: movies.id, limit: 10))) == ["m3", "m1", "m4", "m2"])
    #expect(ids(try store.fetch(.recentlyAdded(in: shows.id, limit: 2))) == ["e3", "e2"])
}

@Test func seasonsAndEpisodesInOrder() async throws {
    let items = sampleItems().reversed() + [
        season("s1-0", of: "s1", nil),
        episode("e0", "Unnumbered", series: "s1", seriesName: "Breaking Bad", season: "s1-1", seasonNumber: 1, number: nil),
    ]
    let store = try await store(with: Array(items))
    #expect(ids(try store.fetch(.seasons(of: "s1"))) == ["s1-1", "s1-2", "s1-0"])
    #expect(ids(try store.fetch(.episodes(of: "s1-1"))) == ["e1", "e2", "e0"])
    #expect(ids(try store.fetch(.episodes(ofSeries: "s1"))) == ["e1", "e2", "e0", "e3"])
}

@Test func showHoldsTheSeriesItsSeasonsAndItsEpisodes() async throws {
    let store = try await store(with: sampleItems())
    #expect(Set(ids(try store.fetch(.show("s1")))) == ["s1", "s1-1", "s1-2", "e1", "e2", "e3"])
    #expect(try store.fetch(.show("m1")).map(\.id) == ["m1"])
}

@Test func itemByIDRoundTripsTheWholeItem() async throws {
    let full = MediaItem(
        id: "x", kind: .episode, library: shows.id,
        placement: .episode(.init(seriesID: "s1", seriesName: "Breaking Bad", seasonID: "s1-1", season: 1, number: 3)),
        name: "...And the Bag's in the River", overview: "Walt cleans up.", year: 2008, premiereDate: date(2),
        runtime: 2880, officialRating: "TV-14", communityRating: 8.4, genres: ["Drama"], providerIDs: ["Imdb": "tt1054724"],
        images: ImageTags(tags: [.primary: "abc"], parentTags: [.backdrop: ImageRef(item: "s1", kind: .backdrop, tag: "def")]),
        dateAdded: date(3), userData: UserData(played: false, position: 12, lastPlayed: date(4), favorite: true)
    )
    let store = try await store(with: [full])
    #expect(try store.fetch(.item("x")) == full)
    #expect(try store.fetch(.item("missing")) == nil)
}

@Test func searchMatchesWordPrefixesAndSeriesNames() async throws {
    let store = try await store(with: sampleItems())
    #expect(ids(try store.fetch(.search("bla run"))) == ["m3"])
    #expect(ids(try store.fetch(.search("amelie"))) == ["m2"])
    #expect(try store.fetch(.search("   ")).isEmpty)
    let breaking = ids(try store.fetch(.search("breaking")))
    #expect(breaking.first == "s1")
    #expect(Set(breaking) == ["s1", "e1", "e2", "e3"])
}

@Test func searchFollowsRenames() async throws {
    let store = try await store(with: sampleItems())
    try await store.upsert([movie("m4", "Heat", added: 2)])
    #expect(try store.fetch(.search("zodiac")).isEmpty)
    #expect(ids(try store.fetch(.search("hea"))) == ["m4"])

    try await store.upsert([episode("e1", "Pilot", series: "s1", seriesName: "Better Call Saul", season: "s1-1", seasonNumber: 1, number: 1)])
    #expect(ids(try store.fetch(.search("saul"))) == ["e1"])
}

@Test func observeEmitsWhenRowsChange() async throws {
    let store = try await store(with: sampleItems())
    var updates = store.observe(.continueWatching(limit: 10)).makeAsyncIterator()
    #expect(try await updates.next() == [])
    let resumed = movie("m1", "The Matrix", sortName: "matrix", added: 3, userData: UserData(position: 90, lastPlayed: date(10)))
    try await store.upsert([resumed])
    #expect(try await updates.next() == [resumed])
}

@Test func corruptDatabaseOpensEmpty() async throws {
    let directory = temporaryCache()
    try FileManager.default.createDirectory(at: directory.root, withIntermediateDirectories: true)
    try Data(repeating: 0x5A, count: 8192).write(to: directory.database)
    let store = try LibraryStore(directory: directory)
    #expect(try store.fetch(.items(in: movies, sortedBy: .name)).isEmpty)
    try await store.upsert(sampleItems())
    #expect(try store.fetch(.items(in: movies, sortedBy: .name)).count == 4)
}

@Test func reopeningKeepsRows() async throws {
    let directory = temporaryCache()
    try await LibraryStore(directory: directory).upsert(sampleItems())
    #expect(try LibraryStore(directory: directory).fetch(.items(in: movies, sortedBy: .name)).count == 4)
}

@Test func byTMDBIndexesMoviesAndShowsSeparately() async throws {
    var matrix = movie("m1", "The Matrix")
    matrix.providerIDs = ["Tmdb": "603", "Imdb": "tt0133093"]
    var lowercase = movie("m2", "Amélie")
    lowercase.providerIDs = ["tmdb": "194"]
    var show = series("s1", "Breaking Bad")
    show.providerIDs = ["Tmdb": "1396"]
    var sameNumber = series("s2", "A show numbered like The Matrix")
    sameNumber.providerIDs = ["Tmdb": "603"]
    var pilot = episode("e1", "Pilot", series: "s1", seriesName: "Breaking Bad", season: nil, seasonNumber: 1, number: 1)
    pilot.providerIDs = ["Tmdb": "62085"]
    let store = try await store(with: [matrix, lowercase, show, sameNumber, pilot, movie("m3", "No ids")])

    #expect(try store.fetch(.byTMDB) == [
        TMDBKey(kind: .movie, id: 603): "m1",
        TMDBKey(kind: .movie, id: 194): "m2",
        TMDBKey(kind: .series, id: 1396): "s1",
        TMDBKey(kind: .series, id: 603): "s2",
    ])
}
