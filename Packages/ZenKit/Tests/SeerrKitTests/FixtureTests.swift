import Foundation
import Testing
@testable import SeerrKit

// Parsing against responses recorded from the local Seerr by
// scripts/test-server/capture-seerr-fixtures.py. TMDB data drifts between captures, so
// these assert stable facts (ids, titles, dates) and shapes, not counts.

private func fixture<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}

private func details(_ name: String, _ type: MediaType) throws -> TitleDetails {
    try fixture(name, as: TitleDTO.self).details(as: type)
}

@Test func trendingKeepsMoviesAndShowsWithArtwork() throws {
    let page = try fixture("discover_trending", as: PageDTO.self).titles
    #expect(page.items.count == 20)
    #expect(page.page == 1)
    #expect(page.nextPage == 2)
    #expect(Set(page.items.map(\.mediaType)) == [.movie, .tv])
    #expect(page.items.allSatisfy { !$0.title.isEmpty && $0.year != nil && $0.poster != nil })
    #expect(page.items.allSatisfy { $0.availability == .unknown })
}

@Test func trendingTitlesNameTheirFirstGenre() throws {
    let items = try fixture("discover_trending", as: PageDTO.self).titles.items
    #expect(items.first { $0.title == "Avengers: Doomsday" }?.genre == "Science Fiction")
    #expect(items.first { $0.title == "Clayface" }?.genre == "Horror")
    #expect(items.allSatisfy { $0.genre != nil })
}

@Test func showsTakeTheirNameAndFirstAirDate() throws {
    let shows = try fixture("discover_tv", as: PageDTO.self).titles.items
    #expect(!shows.isEmpty)
    #expect(shows.allSatisfy { $0.mediaType == .tv && !$0.title.isEmpty && $0.year != nil })
}

@Test func searchFindsBigBuckBunny() throws {
    let page = try fixture("search_big_buck_bunny", as: PageDTO.self).titles
    #expect(page.nextPage == nil)
    let bunny = try #require(page.items.first)
    #expect(bunny.tmdbID == 10378)
    #expect(bunny.id == "movie-10378")
    #expect(bunny.title == "Big Buck Bunny")
    #expect(bunny.year == 2008)
    #expect(bunny.overview.contains("Bunny"))
    #expect(bunny.poster?.url(.w780).absoluteString == "https://image.tmdb.org/t/p/w780/i9jJzvoXET4D9pOkoEwncSdNNER.jpg")
    #expect(bunny.backdrop != nil)

    // A stub entry with an empty release date and no artwork.
    let stub = try #require(page.items.last)
    #expect(stub.year == nil)
    #expect(stub.poster == nil)
}

@Test func searchDropsPeopleAndCollections() throws {
    let json = """
    {"page":1,"totalPages":3,"totalResults":50,"results":[
      {"id":1,"mediaType":"person","name":"Keanu Reeves","profilePath":"/k.jpg"},
      {"id":2,"mediaType":"collection","title":"The Matrix Collection"},
      {"id":603,"mediaType":"movie","title":"The Matrix","releaseDate":"1999-03-30","overview":"","posterPath":null,
       "mediaInfo":{"status":5,"seasons":[],"requests":[]}},
      {"id":1399,"mediaType":"tv","name":"Game of Thrones","firstAirDate":"2011-04-17"}
    ]}
    """
    let page = try JSONDecoder().decode(PageDTO.self, from: Data(json.utf8)).titles
    #expect(page.items.map(\.id) == ["movie-603", "tv-1399"])
    #expect(page.items.map(\.availability) == [.available, .unknown])
    #expect(page.nextPage == 2)
}

@Test func movieDetailsCarryTheIMDbID() throws {
    let movie = try details("movie_unrequested", .movie)
    #expect(movie.summary.tmdbID == 10378)
    #expect(movie.summary.title == "Big Buck Bunny")
    #expect(movie.imdbID == "tt1254207")
    #expect(movie.seasons.isEmpty)
    #expect(movie.summary.availability == .unknown)
    #expect(movie.summary.availability.canRequest)
    // TMDB's trailers, the clip left out; Seerr gives Vimeo videos no URL.
    #expect(movie.trailers == [URL(string: "https://www.youtube.com/watch?v=yUQM7H4Swgw")!, URL(string: "https://vimeo.com/798022")!])
}

@Test func requestedMovieIsOnItsWay() throws {
    let movie = try details("movie_requested", .movie)
    #expect(movie.summary.availability == .processing)
    #expect(!movie.summary.availability.canRequest)
}

@Test func showDetailsListSeasonsWithoutSpecials() throws {
    let show = try details("tv_unrequested", .tv)
    #expect(show.summary.title == "Breaking Bad")
    #expect(show.summary.year == 2008)
    #expect(show.imdbID == "tt0903747")
    #expect(show.tvdbID == 81189)
    #expect(show.seasons.map(\.number) == [1, 2, 3, 4, 5])
    #expect(show.seasons.first?.name == "Season 1")
    #expect(show.seasons.first?.episodeCount == 7)
    #expect(show.seasons.allSatisfy { $0.availability == .unknown })
    #expect(show.trailers == [URL(string: "https://www.youtube.com/watch?v=VFkjBy2b50Q")!])
}

@Test func requestedSeasonReadsFromItsRequest() throws {
    // Without a download service Seerr leaves `mediaInfo.seasons` empty, so season 1's
    // status comes from the approved request that names it.
    let show = try details("tv_requested", .tv)
    #expect(show.summary.availability == .processing)
    #expect(show.seasons.map(\.availability) == [.processing, .unknown, .unknown, .unknown, .unknown])
}

@Test func seasonStatusWinsOverRequests() throws {
    let json = """
    {"status":4,"seasons":[{"seasonNumber":1,"status":5},{"seasonNumber":2,"status":1}],
     "requests":[{"status":1,"seasons":[{"seasonNumber":2,"status":1}]},{"status":3,"seasons":[{"seasonNumber":3,"status":3}]}]}
    """
    let media = try JSONDecoder().decode(MediaInfoDTO.self, from: Data(json.utf8))
    #expect((1...4).map(media.availability(ofSeason:)) == [.available, .pending, .unknown, .unknown])
}

@Test func createdRequestsReportTheirStatus() throws {
    #expect(RequestStatus(try fixture("request_movie", as: RequestDTO.self).status) == .approved)
    let show = try fixture("request_tv", as: RequestDTO.self)
    #expect(RequestStatus(show.status) == .approved)
    #expect(show.seasons?.map(\.seasonNumber) == [1])
}

@Test func usersAndQuickConnectParse() throws {
    #expect(try fixture("auth_jellyfin", as: UserDTO.self).user == SeerrUser(id: 1, displayName: "zen"))
    #expect(try fixture("auth_me", as: UserDTO.self).user == SeerrUser(id: 1, displayName: "zen"))
    let code = try fixture("quickconnect_initiate", as: QuickConnectDTO.self)
    #expect(code.code.count == 6)
    #expect(code.secret.count >= 8)
}

@Test func statusesFollowSeerrsNumbers() {
    #expect((1...8).map(Availability.init) == [
        .unknown, .pending, .processing, .partiallyAvailable, .available, .blocklisted, .deleted, .unrecognized(8),
    ])
    #expect((1...6).map(RequestStatus.init) == [.pending, .approved, .declined, .failed, .completed, .unrecognized(6)])
}

@Test func queriesEncodeEverythingButUnreservedCharacters() {
    let connection = Connection(baseURL: URL(string: "http://seerr.local:5055/seerr")!, cookie: nil, session: .shared)
    let url = connection.url("/search", ["query": "Fast & Furious (2001)! it's+*", "page": "1"])
    #expect(url.absoluteString == "http://seerr.local:5055/seerr/api/v1/search?page=1&query=Fast%20%26%20Furious%20%282001%29%21%20it%27s%2B%2A")
}

@Test func seasonEpisodesComeInOrderWithStills() throws {
    let episodes = try fixture("tv_season", as: SeasonDetailsDTO.self).episodes.map(\.episode)
    #expect(episodes.map(\.number) == Array(1...7))
    #expect(episodes[0].name == "Pilot")
    #expect(!episodes[0].overview.isEmpty)
    // Seerr hands out an `original`-size URL; the client keeps the path so the app picks the size.
    #expect(episodes[0].still?.url(.w500).absoluteString == "https://image.tmdb.org/t/p/w500/ydlY3iPfeOAvu8gVqrxPoMvzNCn.jpg")
}

@Test func sessionsRoundTripThroughCodable() throws {
    let session = SeerrSession(baseURL: URL(string: "http://seerr.local:5055")!, cookie: "s%3Aabc.def")
    #expect(try JSONDecoder().decode(SeerrSession.self, from: JSONEncoder().encode(session)) == session)
}

@Test func imageSizeIsTheSmallestAtLeastAsWide() {
    #expect(TMDBImage.Size.atLeast(1) == .w342)
    #expect(TMDBImage.Size.atLeast(342) == .w342)
    #expect(TMDBImage.Size.atLeast(343) == .w500)
    #expect(TMDBImage.Size.atLeast(880) == .w1280)
    #expect(TMDBImage.Size.atLeast(1281) == .original)
    #expect(TMDBImage(path: "/a.jpg").url(width: 3840).absoluteString == "https://image.tmdb.org/t/p/original/a.jpg")
}
