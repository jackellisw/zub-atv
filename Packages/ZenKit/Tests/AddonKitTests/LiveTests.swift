import Foundation
import Testing
@testable import AddonKit

// Against Stremio's public Hello World sample addon, the one public addon found that answers
// a movie with an http `url` stream without a key (Big Buck Bunny), next to torrent and YouTube
// streams. Skipped when the addon cannot be reached in a few seconds (offline, or it moved).

private let helloWorld = "https://addon-helloworld.vercel.app/manifest.json"

private let reachable: @Sendable () async -> Bool = {
    var request = URLRequest(url: URL(string: helloWorld)!)
    request.timeoutInterval = 5
    let status = try? await (URLSession.shared.data(for: request).1 as? HTTPURLResponse)?.statusCode
    return status == 200
}

@Suite(.enabled("needs the Hello World addon online", reachable))
struct LiveTests {
    @Test func installAndFetchHTTPStream() async throws {
        let client = AddonClient()
        let addon = try await client.install(link: "stremio://addon-helloworld.vercel.app")
        #expect(addon.id == "org.stremio.helloworld")
        #expect(addon.manifestURL.absoluteString == helloWorld)

        let bunny = await client.streams(for: .movie(imdb: "tt1254207"), from: [addon])
        #expect(!bunny.isEmpty)
        #expect(bunny.allSatisfy { ["http", "https"].contains($0.url.scheme) })

        // Night of the Living Dead is a torrent there, so nothing playable comes back.
        #expect(await client.streams(for: .movie(imdb: "tt0063350"), from: [addon]).isEmpty)
    }
}
