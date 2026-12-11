import Foundation
import Synchronization
import Testing
import ZenCache
import ZenCore

/// Plex's theme library and the server's audio stream as a stub: an mp3's bytes for any URL but
/// ones whose last path component starts with 404, which it does not have. Counts requests per URL.
final class ThemeStub: URLProtocol, @unchecked Sendable {
    static let requests = Mutex<[URL: Int]>([:])
    static let song = Data("ID3 not really an mp3".utf8)
    static let missing = "404"

    static func count(_ url: URL) -> Int {
        requests.withLock { $0[url, default: 0] }
    }

    static func plexCount(_ tvdbID: String) -> Int {
        count(URL(string: "https://tvthemes.plexapp.com/\(tvdbID).mp3")!)
    }

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ThemeStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        Self.requests.withLock { $0[url, default: 0] += 1 }
        let status = url.lastPathComponent.hasPrefix(Self.missing) ? 404 : 200
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!,
                            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: status == 200 ? Self.song : Data("Not Found".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite struct ThemeSongCacheTests {
    private func unique(_ prefix: String = "811") -> String { "\(prefix)\(Int.random(in: 100_000...999_999))" }

    /// A server whose show `id` keeps a theme song, at a URL unique to this test.
    private func server(withThemeFor id: ItemID) -> (FakeServer, URL) {
        let server = FakeServer()
        let stream = URL(string: "https://fake.test/Audio/\(UUID().uuidString)/stream")!
        server.state.withLock { $0.themes[id] = stream }
        return (server, stream)
    }

    @Test func downloadsOnceThenReadsTheDisk() async throws {
        let directory = temporaryCache()
        let id = unique()
        let sources: [ThemeSource] = [.plex(tvdbID: id)]
        let file = try #require(await ThemeSongCache(directory: directory, server: FakeServer(), session: ThemeStub.session).file(for: sources))
        #expect(try Data(contentsOf: file) == ThemeStub.song)
        // A new cache on the same folder, as after a relaunch: the file, without a request.
        #expect(await ThemeSongCache(directory: directory, server: FakeServer(), session: ThemeStub.session).file(for: sources) == file)
        #expect(ThemeStub.plexCount(id) == 1)
    }

    @Test func aShowWithoutAThemeIsAskedForOnce() async {
        let cache = ThemeSongCache(directory: temporaryCache(), server: FakeServer(), session: ThemeStub.session)
        let id = unique(ThemeStub.missing)
        #expect(await cache.file(for: [.plex(tvdbID: id)]) == nil)
        #expect(await cache.file(for: [.plex(tvdbID: id)]) == nil)
        #expect(ThemeStub.plexCount(id) == 1)
    }

    @Test func theServersOwnSongComesBeforePlex() async throws {
        let show = ItemID(rawValue: unique("show"))
        let (server, stream) = server(withThemeFor: show)
        let tvdbID = unique()
        let cache = ThemeSongCache(directory: temporaryCache(), server: server, session: ThemeStub.session)
        let file = try #require(await cache.file(for: ThemeSource.lookup(title: show, tvdbID: tvdbID)))
        #expect(try Data(contentsOf: file) == ThemeStub.song)
        #expect(ThemeStub.count(stream) == 1)
        #expect(ThemeStub.plexCount(tvdbID) == 0)
    }

    @Test func plexPlaysWhenTheServerHasNoSong() async throws {
        let server = FakeServer()
        let show = ItemID(rawValue: unique("show"))
        let tvdbID = unique()
        let cache = ThemeSongCache(directory: temporaryCache(), server: server, session: ThemeStub.session)
        let sources = ThemeSource.lookup(title: show, tvdbID: tvdbID)
        let file = try #require(await cache.file(for: sources))
        #expect(await cache.file(for: sources) == file)
        // The server's answer of none is remembered, and Plex's file is on disk.
        #expect(server.state.withLock { $0.themeLookups } == 1)
        #expect(ThemeStub.plexCount(tvdbID) == 1)
    }

    @Test func aTitleWithoutATVDBIDHasOnlyTheServersSong() async throws {
        let movie = ItemID(rawValue: unique("movie"))
        let (server, stream) = server(withThemeFor: movie)
        #expect(ThemeSource.lookup(title: movie, tvdbID: nil) == [.server(movie)])
        let cache = ThemeSongCache(directory: temporaryCache(), server: server, session: ThemeStub.session)
        #expect(await cache.file(for: ThemeSource.lookup(title: movie, tvdbID: nil)) != nil)
        #expect(ThemeStub.count(stream) == 1)
    }
}
