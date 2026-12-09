import Foundation
import Testing
import ZenCache
import ZenCore
@testable import SeerrKit
@testable import ZenDiscover

private func trending(
    _ type: MediaType, _ tmdb: Int, _ name: String, backdrop: String? = "/\(UUID().uuidString).jpg",
    availability: Availability = .unknown, rating: Double? = nil
) -> DiscoverTitle {
    DiscoverTitle(
        tmdbID: tmdb, mediaType: type, title: name, year: 2026, overview: "\(name) from TMDB.", poster: nil,
        backdrop: backdrop.map(TMDBImage.init(path:)), availability: availability, rating: rating, releaseDate: "2020-01-01"
    )
}

private func tmdbBackdrop(_ title: DiscoverTitle) -> HeroItem.Artwork {
    .remote(URL(string: "https://image.tmdb.org/t/p/original\(title.backdrop!.path)")!)
}

/// A movie or show on the server, with a backdrop and logo unless told otherwise.
private func onServer(_ id: ItemID, _ kind: ItemKind, _ name: String, artwork: Bool = true, added: Int = 0) -> MediaItem {
    MediaItem(
        id: id, kind: kind, name: name, overview: "\(name) from the server.", year: 2020, communityRating: 8.2,
        images: artwork ? ImageTags(tags: [.backdrop: "b-\(id)", .logo: "l-\(id)"]) : ImageTags(),
        dateAdded: Date(timeIntervalSince1970: Double(added))
    )
}

private func episode(_ id: ItemID, of show: ItemID) -> MediaItem {
    MediaItem(
        id: id, kind: .episode,
        placement: .episode(.init(seriesID: show, seriesName: "", seasonID: nil, season: 1, number: 1)),
        name: "Episode", images: ImageTags(tags: [.primary: "still"])
    )
}

private func titles(_ items: [HeroItem]) -> [String] { items.map(\.title) }

// The Matrix (TMDB movie 603) and Severance (TMDB show 95396) are on the server.
private let matrix = onServer("jf-matrix", .movie, "The Matrix")
private let severance = onServer("jf-severance", .series, "Severance")
private let library: [ItemID: MediaItem] = [matrix.id: matrix, severance.id: severance]
private let index: [TMDBKey: ItemID] = [TMDBKey(kind: .movie, id: 603): matrix.id, TMDBKey(kind: .series, id: 95396): severance.id]

// MARK: Trending

@Test func aTrendingTitleOnTheServerOpensTheServerCopyInItsArtwork() {
    let items = HeroItem.trending([trending(.movie, 603, "The Matrix", rating: 7.9)], onServer: index, library: { library[$0] })

    #expect(items.count == 1)
    let hero = items[0]
    #expect(hero.destination == .library("jf-matrix"))
    #expect(hero.backdrop == .server(ImageRef(item: "jf-matrix", kind: .backdrop, tag: "b-jf-matrix")))
    #expect(hero.logo == ImageRef(item: "jf-matrix", kind: .logo, tag: "l-jf-matrix"))
    #expect(hero.badge == .onServer)
    #expect(hero.title == "The Matrix")
    #expect(hero.overview == "The Matrix from the server.")
    #expect(hero.rating == 8.2)
    #expect(hero.mediaType == .movie)
}

@Test func aTrendingTitleTheServerLacksOpensTheDiscoverPageInTMDBsArtwork() {
    let bunny = trending(.movie, 10378, "Big Buck Bunny", availability: .pending, rating: 6.4)
    let items = HeroItem.trending([bunny], onServer: index, library: { library[$0] })

    #expect(items.count == 1)
    let hero = items[0]
    #expect(hero.destination == .discover(bunny))
    #expect(hero.backdrop == tmdbBackdrop(bunny))
    #expect(hero.logo == nil)
    #expect(hero.badge == .requested)
    #expect(hero.rating == 6.4)
    #expect(hero.year == 2026)
    #expect(hero.overview == "Big Buck Bunny from TMDB.")
}

@Test func showsMatchTheServerByKindAsWellAsId() {
    let items = HeroItem.trending(
        [trending(.tv, 95396, "Severance"), trending(.movie, 95396, "A movie numbered like Severance")],
        onServer: index, library: { library[$0] }
    )
    #expect(items[0].destination == .library("jf-severance"))
    #expect(items[0].mediaType == .tv)
    #expect(items[1].badge == nil, "TMDB numbers movies and shows apart: movie 95396 is not on the server")
    #expect(items[1].mediaType == .movie)
}

@Test func aServerCopyWithoutArtworkBorrowsTMDBsBackdrop() {
    let bare = onServer("jf-bare", .movie, "Bare", artwork: false)
    let title = trending(.movie, 1, "Bare")
    let items = HeroItem.trending([title], onServer: [TMDBKey(kind: .movie, id: 1): bare.id], library: { $0 == bare.id ? bare : nil })
    #expect(items.first?.destination == .library("jf-bare"))
    #expect(items.first?.backdrop == tmdbBackdrop(title))
    #expect(items.first?.logo == nil)
}

@Test func titlesWithoutABackdropAreLeftOutAndTheBannerStopsAtEight() {
    let list = (1...12).map { trending(.movie, $0, "Title \($0)", backdrop: [3, 5].contains($0) ? nil : "/\($0).jpg") }
    let items = HeroItem.trending(list, onServer: [:], library: { _ in nil })
    #expect(titles(items) == ["Title 1", "Title 2", "Title 4", "Title 6", "Title 7", "Title 8", "Title 9", "Title 10"])
}

// MARK: Falling back to the library

@Test func signedOutOfSeerrTheBannerShowsTheLibrarysNewestTitles() {
    let movie = onServer("jf-new-movie", .movie, "New Movie")
    let noArt = onServer("jf-no-art", .movie, "No Art", artwork: false)
    // Newest first: two new episodes of Severance, a movie without a backdrop, a movie.
    let recent = [episode("ep2", of: severance.id), noArt, episode("ep1", of: severance.id), movie]
    let lookup: (ItemID) -> MediaItem? = { library[$0] }

    let items = HeroItem.list(
        after: .signedOut, showing: [], onServer: index, library: lookup, recent: { recent }
    )

    #expect(titles(items) == ["Severance", "New Movie"], "each show once, at its newest episode; no title without a backdrop")
    #expect(items[0].destination == .library("jf-severance"))
    #expect(items[0].mediaType == .tv)
    #expect(items[0].backdrop == .server(ImageRef(item: "jf-severance", kind: .backdrop, tag: "b-jf-severance")))
    #expect(items.allSatisfy { $0.badge == nil }, "every one is in the library; the badge would say nothing")
}

@Test func whatSeerrAnswersDecidesTheBanner() {
    let lookup: (ItemID) -> MediaItem? = { library[$0] }
    let recent = [onServer("jf-new", .movie, "Newest")]
    let shown = HeroItem.trending([trending(.movie, 1, "Yesterday's Trending")], onServer: [:], library: lookup)
    func banner(_ answer: TrendingAnswer, showing current: [HeroItem]) -> [String] {
        titles(HeroItem.list(after: answer, showing: current, onServer: index, library: lookup, recent: { recent }))
    }

    #expect(banner(.titles([trending(.tv, 2, "Today's Trending")]), showing: shown) == ["Today's Trending"])
    #expect(banner(.signedOut, showing: shown) == ["Newest"], "signed out: the library, never a stale trending list")
    #expect(banner(.failed, showing: shown) == ["Yesterday's Trending"], "Seerr down: keep what is showing")
    #expect(banner(.failed, showing: []) == ["Newest"], "Seerr down with nothing showing: the library")
    #expect(banner(.titles([trending(.movie, 3, "No Backdrop", backdrop: nil)]), showing: shown) == ["Newest"])
}

@Test func theSavedBannerReadsBackTheSame() throws {
    let items = HeroItem.trending(
        [trending(.movie, 603, "The Matrix"), trending(.movie, 10378, "Big Buck Bunny", availability: .unrecognized(9), rating: 6.4)],
        onServer: index, library: { library[$0] }
    )
    let decoded = try JSONDecoder().decode([HeroItem].self, from: JSONEncoder().encode(items))
    #expect(decoded == items)
}

@Test func theBannerCarriesTheFactsItsLineShows() {
    var film = onServer("jf-heat", .movie, "Heat")
    film.genres = ["Crime", "Drama"]
    film.officialRating = "R"
    film.criticRating = 88
    let movie = trending(.movie, 949, "Heat", rating: 7.9)
    let hero = HeroItem.trending([movie], onServer: [TMDBKey(kind: .movie, id: 949): film.id], library: { $0 == film.id ? film : nil })[0]
    #expect(hero.genre == "Crime")
    #expect(hero.officialRating == "R")
    #expect(hero.criticRating == 88)
    #expect(hero.rating == 8.2, "the server's own rating leads")
    #expect(hero.tmdbRating == 7.9, "TMDB's shows beside it")

    var unrated = trending(.tv, 1, "Elsewhere", rating: 6.1)
    unrated.genre = "Drama"
    let tmdbOnly = HeroItem.trending([unrated], onServer: [:], library: { _ in nil })[0]
    #expect(tmdbOnly.genre == "Drama")
    #expect(tmdbOnly.rating == 6.1)
    #expect(tmdbOnly.tmdbRating == nil, "TMDB's rating is already the star")
}

@Test func aBannerSavedBeforeItsFactsStillOpens() throws {
    let saved = #"[{"title":"Old","mediaType":"movie","overview":"","backdrop":{"remote":{"_0":"https://example.com/b.jpg"}},"destination":{"library":{"_0":"jf-old"}}}]"#
    let items = try JSONDecoder().decode([HeroItem].self, from: Data(saved.utf8))
    #expect(items.map(\.title) == ["Old"])
    #expect(items[0].genre == nil && items[0].officialRating == nil)
}

// MARK: Taking turns

private func carousel(_ names: String...) -> HeroCarousel {
    // TMDB ids from the names, so the same name is the same title in another list.
    let list = names.map { name in trending(.movie, name.unicodeScalars.reduce(0) { $0 * 31 + Int($1.value) }, name) }
    return HeroCarousel(items: HeroItem.trending(list, onServer: [:], library: { _ in nil }))
}

@Test func theBannerMovesOnByItselfAndWrapsRound() {
    var banner = carousel("A", "B", "C")
    var shown = [banner.current?.title]
    for _ in 0..<3 {
        #expect(banner.advancesOnItsOwn)
        banner.advance()
        shown.append(banner.current?.title)
    }
    #expect(shown == ["A", "B", "C", "A"])
}

@Test func focusHoldsTheBannerStillAndLeftAndRightMoveIt() {
    var banner = carousel("A", "B", "C")
    banner.isFocused = true
    #expect(!banner.advancesOnItsOwn)
    banner.advance()
    #expect(banner.current?.title == "A")
    banner.move(by: -1)
    #expect(banner.current?.title == "C", "left from the first wraps to the last")
    banner.move(by: 1)
    banner.move(by: 1)
    #expect(banner.current?.title == "B")
    banner.isFocused = false
    banner.advance()
    #expect(banner.current?.title == "C")
}

@Test func theNextTitleIsTheOneToLoadAhead() {
    var banner = carousel("A", "B", "C")
    #expect(banner.upcoming?.title == "B")
    banner.move(by: 2)
    #expect(banner.upcoming?.title == "A")
    #expect(carousel("Alone").upcoming == nil)
    #expect(!carousel("Alone").advancesOnItsOwn)
    #expect(HeroCarousel().current == nil)
}

@Test func newTitlesKeepTheOneOnScreenWhenTheyStillHaveIt() {
    var banner = carousel("A", "B", "C")
    banner.move(by: 1)
    banner.replace(with: carousel("X", "B", "Y").items)
    #expect(banner.current?.title == "B")
    banner.replace(with: carousel("P", "Q").items)
    #expect(banner.current?.title == "P")
    banner.move(by: 1)
    banner.replace(with: [])
    #expect(banner.current == nil)
}
