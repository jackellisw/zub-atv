import Foundation
import Synchronization
import Testing
import ZenCache

/// Plex's theme library as a stub: an mp3's bytes for any id but 404s, which it does not have.
/// Counts requests per URL.
final class ThemeStub: URLProtocol, @unchecked Sendable {
    static let requests = Mutex<[URL: Int]>([:])
    static let song = Data("ID3 not really an mp3".utf8)
    static let missing = "404"

    static func count(_ id: String) -> Int {
        requests.withLock { $0[URL(string: "https://tvthemes.plexapp.com/\(id).mp3")!, default: 0] }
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
    @Test func downloadsOnceThenReadsTheDisk() async throws {
        let directory = temporaryCache()
        let id = "811\(Int.random(in: 100_000...999_999))"
        let file = try #require(await ThemeSongCache(directory: directory, session: ThemeStub.session).file(tvdbID: id))
        #expect(try Data(contentsOf: file) == ThemeStub.song)
        // A new cache on the same folder, as after a relaunch: the file, without a request.
        #expect(await ThemeSongCache(directory: directory, session: ThemeStub.session).file(tvdbID: id) == file)
        #expect(ThemeStub.count(id) == 1)
    }

    @Test func aShowWithoutAThemeIsAskedForOnce() async {
        let cache = ThemeSongCache(directory: temporaryCache(), session: ThemeStub.session)
        let id = "\(ThemeStub.missing)\(Int.random(in: 100_000...999_999))"
        #expect(await cache.file(tvdbID: id) == nil)
        #expect(await cache.file(tvdbID: id) == nil)
        #expect(ThemeStub.count(id) == 1)
    }
}
