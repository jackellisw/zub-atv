import Testing
import ZenCore
@testable import SeerrKit
@testable import ZenDiscover

private func movies(_ ids: ClosedRange<Int>) -> [DiscoverTitle] {
    ids.map { DiscoverTitle(tmdbID: $0, mediaType: .movie, title: "\($0)", year: nil, overview: "", poster: nil, backdrop: nil, availability: .unknown) }
}

private let netflix = DiscoverRow.popularOn(.movie, .netflix, region: "GB")
private let appleTV = DiscoverRow.popularOn(.movie, .appleTV, region: "GB")

@Test func aMoviesPageRunsLibraryRowsThenTMDBRowsThenAll() {
    let page = LibrarySection.page(for: .movies, region: "GB", discovers: true)
    #expect(page == [
        .recentlyAdded, .continueWatching,
        .discover(.trending(.movie)), .discover(.popular(.movie)),
        .discover(.popularOn(.movie, WatchProvider(id: 8, name: "Netflix"), region: "GB")),
        .discover(.popularOn(.movie, WatchProvider(id: 350, name: "Apple TV+"), region: "GB")),
        .discover(.popularOn(.movie, WatchProvider(id: 1899, name: "HBO Max"), region: "GB")),
        .discover(.popularOn(.movie, WatchProvider(id: 337, name: "Disney+"), region: "GB")),
        .discover(.popularOn(.movie, WatchProvider(id: 9, name: "Prime Video"), region: "GB")),
        .discover(.popularOn(.movie, WatchProvider(id: 531, name: "Paramount+"), region: "GB")),
        .all,
    ])
}

@Test func aShowsPageAsksForShowsInTheChosenRegion() {
    let page = LibrarySection.page(for: .shows, region: "US", discovers: true)
    #expect(page.contains(.discover(.trending(.tv))))
    #expect(page.contains(.discover(.popularOn(.tv, .netflix, region: "US"))))
    #expect(!page.contains { if case .discover(.popularOn(.movie, _, _)) = $0 { true } else { false } })
}

@Test func withoutSeerrOnlyTheLibraryRowsAndAllShow() {
    #expect(LibrarySection.page(for: .movies, region: "GB", discovers: false) == [.recentlyAdded, .continueWatching, .all])
}

@Test func emptyLibraryRowsAndTMDBRowsStillLoadingOrEmptyAreHidden() {
    let page = LibrarySection.page(for: .movies, region: "GB", discovers: true)
    let shown = LibrarySection.shown(page, filled: [.recentlyAdded], titles: [
        .trending(.movie): movies(1...20),
        .popular(.movie): [],
        netflix: movies(100...119),
    ])
    #expect(shown == [.recentlyAdded, .discover(.trending(.movie)), .discover(netflix), .all])
}

@Test func aRowMostlyRepeatingTheRowsAboveIsHidden() {
    let shown = LibrarySection.shown(
        [.discover(.trending(.movie)), .discover(.popular(.movie)), .discover(netflix), .discover(appleTV), .all],
        filled: [],
        titles: [
            .trending(.movie): movies(1...20),
            // 11 of 20 already in Trending: mostly a repeat.
            .popular(.movie): movies(10...29),
            // Exactly half repeats Trending: still shown.
            netflix: movies(11...30),
            // Every title already shows in Trending or Netflix.
            appleTV: movies(10...29),
        ]
    )
    #expect(shown == [.discover(.trending(.movie)), .discover(netflix), .all])
}

@Test func onlyTheFirstPageCountsTowardRepeats() {
    let shown = LibrarySection.shown(
        [.discover(.trending(.movie)), .discover(.popular(.movie))],
        filled: [],
        // Popular's second page repeats Trending entirely; its first page does not.
        titles: [.trending(.movie): movies(1...20), .popular(.movie): movies(100...119) + movies(1...20)]
    )
    #expect(shown == [.discover(.trending(.movie)), .discover(.popular(.movie))])
}
