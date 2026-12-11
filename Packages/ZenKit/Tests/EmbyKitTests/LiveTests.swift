import Foundation
import Testing
import ZenCore
@testable import EmbyKit

// End to end against the local Emby test server (scripts/test-server/emby-up.sh). Runs only
// when scripts/test-server/.env.emby exists. Each test signs in with its own device id, so
// the token emby-up.sh writes is never needed.

enum Live {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent() // EmbyKitTests
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() // Packages
        .deletingLastPathComponent()

    static func env(_ file: String) -> [String: String]? {
        guard let text = try? String(contentsOf: root.appending(path: "scripts/test-server/\(file)"), encoding: .utf8) else { return nil }
        return Dictionary(text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }, uniquingKeysWith: { $1 })
    }

    static let emby = env(".env.emby")
    static var address: String { emby?["EMBY_URL"] ?? "" }
    static var user: String { emby?["EMBY_USER"] ?? "" }
    static var password: String { emby?["EMBY_PASSWORD"] ?? "" }

    static func signIn(as deviceID: String) -> EmbySignIn {
        EmbySignIn(device: ClientDevice(name: "EmbyKit tests", id: deviceID, appVersion: "0.1"))
    }

    /// One signed-in server shared by the read-only tests.
    static let shared = Task {
        let signIn = Live.signIn(as: "zen-embykit-tests")
        let account = try await signIn.signIn(to: signIn.checkAddress(address), username: user, password: password)
        return EmbyServer(account: account, device: signIn.device)
    }

    static func library(_ kind: LibraryKind) async throws -> Library {
        try #require(try await shared.value.libraries().first { $0.kind == kind })
    }

    static func allItems(_ kind: LibraryKind) async throws -> [MediaItem] {
        var items: [MediaItem] = []
        for try await page in try await shared.value.allItems(in: library(kind)) { items += page }
        return items
    }

    static func item(named name: String, in kind: LibraryKind) async throws -> MediaItem {
        try #require(try await allItems(kind).first { $0.name == name })
    }
}

@Suite(.enabled(if: Live.emby != nil, "needs scripts/test-server/.env.emby (run scripts/test-server/emby-up.sh)"))
struct LiveTests {
    @Test func passwordSignIn() async throws {
        let signIn = Live.signIn(as: "zen-embykit-password")
        let server = try await signIn.checkAddress(Live.address.replacingOccurrences(of: "http://", with: ""))
        #expect(server.version?.hasPrefix("4.") == true)
        #expect(server.url.absoluteString == Live.address)
        let account = try await signIn.signIn(to: server, username: Live.user, password: Live.password)
        #expect(account.kind == .emby)
        #expect(account.userName == Live.user)
        #expect(account.server == server.id)
        #expect(!account.token.isEmpty)
        await #expect(throws: MediaBrowserError.unauthorized) {
            try await signIn.signIn(to: server, username: Live.user, password: "wrong")
        }
    }

    /// Emby and Jellyfin answer the same requests, so each sign-in checks the product name.
    @Test(.enabled(if: Live.env(".env") != nil, "needs the Jellyfin test server too"))
    func jellyfinIsNotEmby() async throws {
        let jellyfin = try #require(Live.env(".env")?["JELLYFIN_URL"].flatMap(URL.init(string:)))
        await #expect(throws: MediaBrowserError.wrongServer(jellyfin)) {
            try await Live.signIn(as: "zen-embykit-wrong").checkAddress(jellyfin.absoluteString)
        }
    }

    /// Setup reads the kind off the typed address, so it can offer the right sign-in.
    @Test(.enabled(if: Live.env(".env") != nil, "needs the Jellyfin test server too"))
    func finderNamesEachServersKind() async throws {
        let device = ClientDevice(name: "EmbyKit tests", id: "zen-embykit-finder", appVersion: "0.1")
        let jellyfin = try #require(Live.env(".env")?["JELLYFIN_URL"])
        #expect(try await ServerFinder.checkAddress(Live.address.replacingOccurrences(of: "http://", with: ""), device: device).kind == .emby)
        #expect(try await ServerFinder.checkAddress(jellyfin, device: device).kind == .jellyfin)
    }

    @Test func signOutRevokesTheToken() async throws {
        let signIn = Live.signIn(as: "zen-embykit-signout")
        let account = try await signIn.signIn(to: signIn.checkAddress(Live.address), username: Live.user, password: Live.password)
        let server = EmbyServer(account: account, device: signIn.device)
        _ = try await server.libraries()
        try await server.signOut()
        await #expect(throws: MediaBrowserError.unauthorized) { try await server.libraries() }
    }

    @Test func librariesAndItemCounts() async throws {
        #expect(try await Live.shared.value.libraries().map(\.kind).sorted { $0.rawValue < $1.rawValue } == [.movies, .shows])
        let movies = try await Live.allItems(.movies)
        let shows = try await Live.allItems(.shows)
        #expect(movies.filter { $0.kind == .movie }.count == 3)
        #expect(shows.filter { $0.kind == .series }.count == 3)
        #expect(shows.filter { $0.kind == .episode }.count == 24)
        #expect(shows.allSatisfy { $0.library != nil })
        #expect(movies.first { $0.name == "Test Pattern" }?.year == 2020)
    }

    @Test func fingerprintsMatchFullRows() async throws {
        let server = try await Live.shared.value
        let library = try await Live.library(.shows)
        let fingerprints = try await server.fingerprints(in: library)
        let rows = try await Live.allItems(.shows)
        #expect(Set(fingerprints.map(\.id)) == Set(rows.map(\.id)))
        #expect(fingerprints.allSatisfy { $0.etag != nil })
        let etags = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.etag) })
        #expect(fingerprints.allSatisfy { etags[$0.id] == $0.etag })

        let fetched = try await server.items(fingerprints.map(\.id))
        #expect(Set(fetched.map(\.id)) == Set(fingerprints.map(\.id)))
        #expect(fetched.allSatisfy { !$0.name.isEmpty })
        #expect(fetched.filter(\.userData.played).count >= 2, "user data needs the user id on Emby")
    }

    @Test func homeRows() async throws {
        let server = try await Live.shared.value
        let nextUp = try await server.nextUp()
        #expect(!nextUp.isEmpty)
        #expect(nextUp.allSatisfy { $0.kind == .episode })
        _ = try await server.continueWatching()
    }

    @Test func childrenComeInOrder() async throws {
        let server = try await Live.shared.value
        let show = try await Live.item(named: "Test Show", in: .shows)
        let seasons = try await server.children(of: show.id)
        #expect(seasons.map(\.kind) == [.season, .season])
        #expect(seasons.map(\.name) == ["Season 1", "Season 2"])
        let episodes = try await server.children(of: seasons[0].id)
        #expect(episodes.compactMap(\.episode?.number) == [1, 2, 3])
        #expect(episodes.allSatisfy { $0.episode?.seriesID == show.id })

        let movie = try await Live.item(named: "Plain MP4", in: .movies)
        await #expect(throws: MediaBrowserError.noChildren(movie.id)) { try await server.children(of: movie.id) }
    }

    @Test func testPatternPlaysDirect() async throws {
        let server = try await Live.shared.value
        let movie = try await Live.item(named: "Test Pattern", in: .movies)
        let source = try await server.playbackSource(for: movie.id)

        #expect(source.audio.count == 2)
        #expect(source.audio.map(\.language) == ["eng", "fre"])
        #expect(Set(source.subtitles.map(\.codec)) == ["subrip", "ass"])
        #expect(source.chapters.count == 6)
        #expect(source.trickplay == nil)
        guard case .server(_, _, let session?) = source.origin else { Issue.record("no play session"); return }
        #expect(!session.isEmpty)

        var range = URLRequest(url: source.url)
        range.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
        let (bytes, response) = try await URLSession.shared.data(for: range)
        #expect((response as? HTTPURLResponse)?.statusCode == 206)
        #expect(bytes.count == 1024)
    }

    @Test func artworkLoadsWithoutAToken() async throws {
        let server = try await Live.shared.value
        let movie = try await Live.item(named: "Test Pattern", in: .movies)
        let ref = try #require(movie.images.ref(.primary, of: movie.id))
        let (image, response) = try await URLSession.shared.data(from: server.imageURL(ref, maxWidth: 300))
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(image.starts(with: [0xFF, 0xD8]), "a JPEG")
    }

    @Test func hdrDemoReportsHDR10() async throws {
        let server = try await Live.shared.value
        let movie = try await Live.item(named: "HDR Demo", in: .movies)
        let source = try await server.playbackSource(for: movie.id)
        #expect(source.video?.range == .hdr10)
        #expect(source.video?.width == 3840)
    }

    /// People need the NFO cast from make-media.sh.
    @Test func detailsCarryPeopleFormatAndTitles() async throws {
        let server = try await Live.shared.value
        let movie = try await Live.item(named: "HDR Demo", in: .movies)
        let details = try await server.details(for: movie.id, media: movie.id)
        #expect(details.format?.badges == ["4K", "HDR10", "5.1"])
        #expect(details.people.map(\.name) == ["Ada Lumen", "Mira Okafor"])

        let show = try await Live.item(named: "Test Show", in: .shows)
        let season = try #require(try await server.children(of: show.id).first)
        let episode = try #require(try await server.children(of: season.id).first)
        let showDetails = try await server.details(for: show.id, media: episode.id)
        #expect(showDetails.people.map(\.character) == ["Captain Ray", "The Pilot"])
        #expect(showDetails.format?.resolution == .hd)

        // HDR Demo's NFO names a YouTube trailer; Test Pattern has a trailer file beside it.
        #expect(details.trailers == Trailers(remote: [URL(string: "https://www.youtube.com/watch?v=aqz-KE-bpKQ")!]))
        let testPattern = try await Live.item(named: "Test Pattern", in: .movies)
        #expect(try await server.details(for: testPattern.id, media: nil).trailers == Trailers(local: 1))
        let trailer = try #require(try await server.localTrailers(of: testPattern.id).first)
        #expect(try await server.playbackSource(for: trailer).url.absoluteString.contains(trailer.rawValue))
        // The test media keeps no theme songs; the route answers with none rather than an error.
        #expect(try await server.themeSong(of: show.id) == nil)

        let ada = try #require(details.people.first)
        #expect(try await server.titles(featuring: ada.id).map(\.name) == ["Test Show", "HDR Demo", "Test Pattern"])
    }

    /// Emby 4.10 finds nothing similar among three sparse test movies (it holds back weak
    /// matches), so this checks only that the route answers and leaves out the title itself.
    @Test func similarAnswers() async throws {
        let server = try await Live.shared.value
        let movie = try await Live.item(named: "Test Pattern", in: .movies)
        #expect(!(try await server.similar(to: movie.id)).contains { $0.id == movie.id })
    }

    /// emby-up.sh sets the libraries' minimum resume duration to zero, since every test file is short.
    @Test func reportsMoveTheResumePosition() async throws {
        let server = try await Live.shared.value
        let movie = try await Live.item(named: "Plain MP4", in: .movies)
        let source = try await server.playbackSource(for: movie.id)
        func position() async throws -> TimeInterval { try #require(try await server.items([movie.id]).first).userData.position }

        try await server.report(.started(position: 0), for: source.origin)
        try await server.report(.progress(position: 20, paused: false), for: source.origin)
        #expect(abs(try await position() - 20) < 0.5)
        try await server.report(.stopped(position: 25), for: source.origin)
        #expect(abs(try await position() - 25) < 0.5)
        #expect(try await server.playbackSource(for: movie.id).startPosition == 25)
        #expect(try await server.continueWatching().contains { $0.id == movie.id })

        try await server.setPlayed(true, item: movie.id)
        #expect(try #require(try await server.items([movie.id]).first).userData.played)
        try await server.setPlayed(false, item: movie.id)
        let reset = try #require(try await server.items([movie.id]).first).userData
        #expect(!reset.played)
        #expect(reset.position == 0)
    }

    /// Marking a season marks its episodes and recounts the series; the sweep sees it as user data
    /// alone, since neither server changes an Etag for it. Long Saga's season 3 has one episode.
    @Test func markingASeasonMarksItsEpisodes() async throws {
        let server = try await Live.shared.value
        let show = try await Live.item(named: "Long Saga", in: .shows)
        let season = try #require(try await server.children(of: show.id).first { $0.name == "Season 3" })
        let episode = try #require(try await server.children(of: season.id).first)
        func rows() async throws -> [ItemID: MediaItem] {
            Dictionary(uniqueKeysWithValues: try await server.items([show.id, season.id, episode.id]).map { ($0.id, $0) })
        }
        let before = try await rows()
        try await server.setPlayed(true, item: season.id)
        let after = try await rows()
        #expect(after[episode.id]?.userData.played == true)
        #expect(after[season.id]?.userData.played == true)
        #expect(after[show.id]?.userData.unplayedCount == (before[show.id]?.userData.unplayedCount).map { $0 - 1 })
        #expect(after.mapValues(\.etag) == before.mapValues(\.etag))
        try await server.setPlayed(false, item: season.id)
        #expect(try await rows()[episode.id]?.userData.played == false)
    }
}
