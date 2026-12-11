import Foundation
import JellyfinKit
import Testing
@testable import SeerrKit

// End to end against the local Seerr (scripts/test-server/seerr-up.sh), which is linked to
// the local Jellyfin (up.sh). Runs only when scripts/test-server/.env exists and a set-up
// Seerr answers at SEERR_URL (default http://localhost:5055). Seerr fetches from TMDB, so
// these need internet. The request tests clear the title first, so they rerun cleanly.

enum Live {
    static let env: [String: String]? = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent() // SeerrKitTests
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() // Packages
            .deletingLastPathComponent()
        guard let text = try? String(contentsOf: root.appending(path: "scripts/test-server/.env"), encoding: .utf8) else { return nil }
        return Dictionary(text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }, uniquingKeysWith: { $1 })
    }()
    static let seerrURL = URL(string: ProcessInfo.processInfo.environment["SEERR_URL"] ?? "http://localhost:5055")!
    static var user: String { env?["JELLYFIN_USER"] ?? "" }
    static var password: String { env?["JELLYFIN_PASSWORD"] ?? "" }

    static func seerrIsReady() async -> Bool {
        guard env != nil,
              let (data, _) = try? await URLSession.shared.data(from: seerrURL.appending(path: "api/v1/settings/public")),
              let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return false }
        return settings["initialized"] as? Bool == true
    }

    static let signIn = SeerrSignIn(baseURL: seerrURL)

    /// One signed-in client shared by the tests. The test user is Seerr's admin, so its
    /// requests are approved on the spot.
    static let shared = Task { SeerrClient(session: try await signIn.signIn(username: user, password: password)) }

    /// Removes the title and its requests from Seerr (admin only), so a request starts fresh.
    static func clear(_ type: MediaType, _ tmdbID: Int) async throws {
        let client = try await shared.value
        let data = try await client.connection.send("GET", "/\(type.rawValue)/\(tmdbID)").data
        let details = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        guard let media = details["mediaInfo"] as? [String: Any], let id = media["id"] as? Int else { return }
        try await client.connection.send("DELETE", "/media/\(id)")
    }

    /// The fake Radarr and Sonarr (scripts/test-server/fake-arr.py) answer, so Seerr can list their options.
    static func fakeArrIsUp() async -> Bool {
        await (try? URLSession.shared.data(from: URL(string: "http://127.0.0.1:7020/radarr/api/v3/system/status")!)) != nil
    }
}

@Suite(.enabled("needs a set-up Seerr (scripts/test-server/up.sh, then seerr-up.sh)") { await Live.seerrIsReady() })
struct LiveTests {
    static let bigBuckBunny = 10378
    static let breakingBad = 1396
    /// Requested by one test only, since the tests run at once.
    static let theWire = 1438

    @Test func passwordSignIn() async throws {
        let session = try await Live.signIn.signIn(username: Live.user, password: Live.password)
        #expect(!session.cookie.isEmpty)
        #expect(session.baseURL == Live.seerrURL)
        #expect(try await SeerrClient(session: session).currentUser().displayName == Live.user)

        await #expect(throws: SeerrError.invalidCredentials) {
            try await Live.signIn.signIn(username: Live.user, password: "wrong")
        }
        let forged = SeerrClient(session: SeerrSession(baseURL: Live.seerrURL, cookie: "s%3Aforged.sig"))
        await #expect(throws: SeerrError.signedOut) { try await forged.currentUser() }
        await #expect(throws: SeerrError.signedOut) { try await forged.discover(.trending(nil)) }
    }

    @Test func quickConnectApprovedByTheAppsJellyfinSession() async throws {
        let jellyfinSignIn = JellyfinSignIn(device: ClientDevice(name: "SeerrKit tests", id: "zen-seerrkit-tests", appVersion: "0.1"))
        let server = try await jellyfinSignIn.checkAddress(try #require(Live.env?["JELLYFIN_URL"]))
        let jellyfin = JellyfinServer(
            account: try await jellyfinSignIn.signIn(to: server, username: Live.user, password: Live.password),
            device: jellyfinSignIn.device
        )

        var states = Live.signIn.quickConnect(approve: jellyfin.authorizeQuickConnect, pollEvery: .milliseconds(200)).makeAsyncIterator()
        guard case .waiting(let code)? = try await states.next() else { Issue.record("expected a code first"); return }
        #expect(code.count == 6)
        guard case .signedIn(let session)? = try await states.next() else { Issue.record("expected a session"); return }
        #expect(try await states.next() == nil)

        let user = try await SeerrClient(session: session).currentUser()
        #expect(user == (try await Live.shared.value.currentUser()))
    }

    @Test func discoverRowsHavePostersAndPages() async throws {
        let client = try await Live.shared.value
        let trending = try await client.discover(.trending(nil))
        #expect(trending.items.count >= 10)
        #expect(trending.nextPage == 2)
        let posters = trending.items.compactMap(\.poster)
        #expect(posters.count >= trending.items.count - 2)

        let (image, response) = try await URLSession.shared.data(from: try #require(posters.first).url(.w342))
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(image.starts(with: [0xFF, 0xD8]), "a JPEG poster")

        let second = try await client.discover(.trending(nil), page: 2)
        #expect(second.page == 2)
        #expect(Set(second.items.map(\.id)) != Set(trending.items.map(\.id)))

        for row in [DiscoverRow.popular(.movie), .upcomingMovies, .trending(.movie)] {
            let titles = try await client.discover(row).items
            #expect(!titles.isEmpty && titles.allSatisfy { $0.mediaType == .movie }, "\(row)")
        }
        let shows = try await client.discover(.popular(.tv)).items
        #expect(!shows.isEmpty && shows.allSatisfy { $0.mediaType == .tv })
        let trendingShows = try await client.discover(.trending(.tv)).items
        #expect(!trendingShows.isEmpty && trendingShows.allSatisfy { $0.mediaType == .tv })
    }

    /// A provider row is a narrower list than plain Popular: Seerr passes the provider and
    /// region on to TMDB rather than dropping them.
    @Test func popularOnAProviderNarrowsTheList() async throws {
        let client = try await Live.shared.value
        let netflix = WatchProvider(id: 8, name: "Netflix")
        let all = try await client.discover(.popular(.movie))
        let onNetflix = try await client.discover(.popularOn(.movie, netflix, region: "GB"))
        #expect(!onNetflix.items.isEmpty && onNetflix.items.allSatisfy { $0.mediaType == .movie })
        #expect(onNetflix.totalPages < all.totalPages)
        let shows = try await client.discover(.popularOn(.tv, WatchProvider(id: 350, name: "Apple TV+"), region: "GB")).items
        #expect(!shows.isEmpty && shows.allSatisfy { $0.mediaType == .tv })
    }

    @Test func searchFindsBigBuckBunny() async throws {
        let results = try await Live.shared.value.search("Big Buck Bunny").items
        let bunny = try #require(results.first { $0.tmdbID == Self.bigBuckBunny })
        #expect(bunny.mediaType == .movie)
        #expect(bunny.title == "Big Buck Bunny")
        #expect(bunny.year == 2008)
        // Characters URLQueryItem would leave bare still reach Seerr intact.
        _ = try await Live.shared.value.search("Fast & Furious (2001)!")
    }

    @Test func detailsGiveExternalIDs() async throws {
        let client = try await Live.shared.value
        let movie = try await client.details(.movie, tmdbID: Self.bigBuckBunny)
        #expect(movie.imdbID == "tt1254207")
        #expect(movie.summary.title == "Big Buck Bunny")

        let show = try await client.details(.tv, tmdbID: Self.breakingBad)
        #expect(show.imdbID == "tt0903747")
        #expect(show.tvdbID == 81189)
        #expect(show.seasons.map(\.number) == [1, 2, 3, 4, 5])
    }

    @Test func movieRequestRoundTrips() async throws {
        let client = try await Live.shared.value
        try await Live.clear(.movie, Self.bigBuckBunny)
        #expect(try await client.details(.movie, tmdbID: Self.bigBuckBunny).summary.availability == .unknown)

        let movie = RequestDraft(media: .movie(tmdbID: Self.bigBuckBunny))
        let status = try await client.request(movie)
        #expect([.pending, .approved].contains(status))
        let after = try await client.details(.movie, tmdbID: Self.bigBuckBunny).summary.availability
        #expect([.pending, .processing].contains(after))
        await #expect(throws: SeerrError.alreadyRequested) { try await client.request(movie) }
        try await Live.clear(.movie, Self.bigBuckBunny)
    }

    @Test func seasonRequestRoundTrips() async throws {
        let client = try await Live.shared.value
        try await Live.clear(.tv, Self.breakingBad)

        let first = RequestDraft(media: .show(tmdbID: Self.breakingBad, seasons: .some([1])))
        let status = try await client.request(first)
        #expect([.pending, .approved].contains(status))
        let seasons = try await client.details(.tv, tmdbID: Self.breakingBad).seasons
        #expect([.pending, .processing].contains(try #require(seasons.first).availability))
        #expect(seasons.dropFirst().allSatisfy { $0.availability == .unknown })
        await #expect(throws: SeerrError.alreadyRequested) { try await client.request(first) }
        try await Live.clear(.tv, Self.breakingBad)
    }

    @Test(.enabled("needs scripts/test-server/fake-arr.py") { await Live.fakeArrIsUp() })
    func theRequestSheetOffersTheServersOptions() async throws {
        let client = try await Live.shared.value
        let show = try await client.details(.tv, tmdbID: Self.breakingBad)
        let flow = try await client.requestFlow(for: show)
        #expect(flow.servers.map(\.server.name) == ["Zen Test Sonarr"], "run seerr-up.sh to register the fake Sonarr")
        #expect(flow.steps == [.seasons, .profile, .rootFolder, .confirm])
        #expect(flow.draft.destination == RequestDestination(server: 0, profile: 6, rootFolder: "/data/tv"))
    }

    /// Every season, to the profile and folder chosen: Seerr records both on the request.
    @Test(.enabled("needs scripts/test-server/fake-arr.py") { await Live.fakeArrIsUp() })
    func anAdvancedRequestGoesWhereItWasSent() async throws {
        let client = try await Live.shared.value
        try await Live.clear(.tv, Self.theWire)
        let draft = RequestDraft(
            media: .show(tmdbID: Self.theWire, seasons: .all),
            destination: RequestDestination(server: 0, profile: 4, rootFolder: "/data/anime")
        )
        _ = try await client.request(draft)
        let data = try await client.connection.send("GET", "/tv/\(Self.theWire)").data
        let media = try #require((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["mediaInfo"] as? [String: Any])
        let request = try #require((media["requests"] as? [[String: Any]])?.first)
        #expect(request["profileId"] as? Int == 4)
        #expect(request["rootFolder"] as? String == "/data/anime")
        #expect(request["serverId"] as? Int == 0)
        let seasons = (request["seasons"] as? [[String: Any]])?.compactMap { $0["seasonNumber"] as? Int }
        #expect(seasons == (try await client.details(.tv, tmdbID: Self.theWire)).seasons.map(\.number))
        try await Live.clear(.tv, Self.theWire)
    }
}
