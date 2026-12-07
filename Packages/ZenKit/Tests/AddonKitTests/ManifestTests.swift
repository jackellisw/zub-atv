import Foundation
import Testing
@testable import AddonKit

private let movie = ContentID.movie(imdb: "tt0133093")
private let episode = ContentID.episode(imdb: "tt0898266", season: 9, episode: 17)

// MARK: - Links

@Test(arguments: [
    // A deep link maps back to https; a Torrentio-style config segment survives.
    ("stremio://torrentio.strem.fun/torbox=KEY|debridoptions=nodownloadlinks/manifest.json",
     "https://torrentio.strem.fun/torbox=KEY%7Cdebridoptions=nodownloadlinks/manifest.json"),
    ("STREMIO://watchhub-us.strem.io/manifest.json", "https://watchhub-us.strem.io/manifest.json"),
    // Missing manifest.json, with and without a trailing slash, with a config segment.
    ("https://addon.example", "https://addon.example/manifest.json"),
    ("https://addon.example/", "https://addon.example/manifest.json"),
    ("https://addon.example/eyJ0b2tlbiI6IngifQ==/", "https://addon.example/eyJ0b2tlbiI6IngifQ==/manifest.json"),
    // A bare host gets https; surrounding whitespace from the paste is dropped.
    ("  addon.example/cfg/manifest.json \n", "https://addon.example/cfg/manifest.json"),
    ("nas.local:7000", "https://nas.local:7000/manifest.json"),
    // Query strings are kept, fragments dropped.
    ("https://addon.example/cfg/manifest.json?token=abc&x=1#top", "https://addon.example/cfg/manifest.json?token=abc&x=1"),
    // The configure page link points at the same addon.
    ("https://addon.example/cfg/configure", "https://addon.example/cfg/manifest.json"),
    // LAN addons over plain http keep their scheme and port.
    ("http://192.168.1.5:7000/manifest.json", "http://192.168.1.5:7000/manifest.json"),
    // Already percent-encoded config is not encoded twice.
    ("https://torrentio.strem.fun/torbox=KEY%7Csort=size/manifest.json", "https://torrentio.strem.fun/torbox=KEY%7Csort=size/manifest.json"),
])
func linksNormalize(link: String, expected: String) {
    #expect(InstalledAddon.manifestURL(fromLink: link)?.absoluteString == expected)
}

@Test(arguments: ["", "   ", "ftp://addon.example/manifest.json", "magnet:?xt=urn:btih:abc", "https://"])
func badLinksAreRejected(link: String) {
    #expect(InstalledAddon.manifestURL(fromLink: link) == nil)
}

@Test func configSegmentReachesTheServerUnchanged() throws {
    let url = try #require(InstalledAddon.manifestURL(fromLink: "stremio://torrentio.strem.fun/torbox=KEY|debridoptions=nodownloadlinks/manifest.json"))
    #expect(url.path(percentEncoded: false) == "/torbox=KEY|debridoptions=nodownloadlinks/manifest.json")
}

// MARK: - Resource URLs

@Test func streamURLsKeepConfigAndQueryAndEncodeTheID() throws {
    let addon = try addon("manifest_torrentio_torbox", at: "https://torrentio.strem.fun/torbox=KEY|sort=size/manifest.json?lang=en")
    #expect(addon.streamURL(for: movie).absoluteString
        == "https://torrentio.strem.fun/torbox=KEY%7Csort=size/stream/movie/tt0133093.json?lang=en")
    #expect(addon.streamURL(for: episode).absoluteString
        == "https://torrentio.strem.fun/torbox=KEY%7Csort=size/stream/series/tt0898266%3A9%3A17.json?lang=en")
}

@Test func streamURLAtHostRoot() throws {
    let addon = try addon("manifest_helloworld", at: "https://addon-helloworld.vercel.app/manifest.json")
    #expect(addon.streamURL(for: episode).absoluteString
        == "https://addon-helloworld.vercel.app/stream/series/tt0898266%3A9%3A17.json")
}

// MARK: - Manifests

@Test func stringResourcesInheritManifestTypesAndPrefixes() throws {
    let hello = try manifest("manifest_helloworld")
    #expect(hello.name == "Hello World Addon")
    #expect(hello.servesStreams(for: movie))
    #expect(hello.servesStreams(for: episode))
    #expect(!hello.servesStreams(for: .movie(imdb: "kitsu:1234")))

    let publicDomain = try manifest("manifest_publicdomain")
    #expect(publicDomain.servesStreams(for: movie))
    #expect(!publicDomain.servesStreams(for: episode)) // types: ["movie"] only
}

@Test func objectResourcesUseTheirOwnTypesAndPrefixes() throws {
    let torrentio = try manifest("manifest_torrentio_torbox")
    #expect(torrentio.servesStreams(for: movie))
    #expect(torrentio.servesStreams(for: episode))
    #expect(!torrentio.servesStreams(for: .movie(imdb: "tmdb:603")))

    // Real manifest with an object stream resource and an SDK config form to skip over.
    let betterMetadata = try manifest("manifest_bettermetadata")
    #expect(betterMetadata.servesStreams(for: movie))
}

@Test func addonWithoutPrefixesServesEveryID() {
    let manifest = AddonManifest(id: "x", version: "1", name: "X", types: ["movie"], resources: [.init(name: "stream")])
    #expect(manifest.servesStreams(for: .movie(imdb: "anything")))
    #expect(!manifest.servesStreams(for: episode))
}

@Test func metadataOnlyAddonServesNoStreams() throws {
    let cinemeta = try manifest("manifest_cinemeta")
    #expect(cinemeta.name == "Cinemeta")
    #expect(!cinemeta.servesStreams(for: movie))
}

@Test func storedManifestRoundTripsAndStaysSmall() throws {
    for name in ["manifest_torrentio_torbox", "manifest_cinemeta", "manifest_bettermetadata"] {
        let parsed = try manifest(name)
        #expect(try JSONDecoder().decode(AddonManifest.self, from: JSONEncoder().encode(parsed)) == parsed)
    }
    // Cinemeta's catalog lists are most of its 6 KB; none of it is stored.
    let cinemeta = try JSONEncoder().encode(manifest("manifest_cinemeta"))
    #expect(cinemeta.count < 500, "stored Cinemeta manifest is \(cinemeta.count) bytes")

    let needsConfig = try manifest("manifest_configuration_required")
    #expect(needsConfig.configurationRequired)
    #expect(try JSONDecoder().decode(AddonManifest.self, from: JSONEncoder().encode(needsConfig)).configurationRequired)
}

@Test func installedListReplacesTheSameAddonInPlace() throws {
    var list: [InstalledAddon] = []
    list.install(try addon("manifest_torrentio_torbox", at: "https://torrentio.strem.fun/torbox=OLD/manifest.json"))
    list.install(try addon("manifest_helloworld", at: "https://addon-helloworld.vercel.app"))
    list.install(try addon("manifest_torrentio_torbox", at: "https://torrentio.strem.fun/torbox=NEW/manifest.json"))
    #expect(list.map(\.name) == ["Torrentio TB", "Hello World Addon"])
    #expect(list[0].manifestURL.absoluteString == "https://torrentio.strem.fun/torbox=NEW/manifest.json")
    let stored = try JSONEncoder().encode(list)
    #expect(try JSONDecoder().decode([InstalledAddon].self, from: stored) == list)
}

// MARK: - ContentID

@Test func contentIDsMatchStremio() {
    #expect(movie.stremioID == "tt0133093")
    #expect(movie.type == .movie)
    #expect(episode.stremioID == "tt0898266:9:17")
    #expect(episode.type == .series)
    #expect(ContentID(stremioID: "tt0898266:9:17") == episode)
    #expect(ContentID(stremioID: "tt0133093") == movie)
}

@Test(arguments: ["", "tt1:2", "tt1:a:2", ":1:2", "tt1:1:2:3"])
func malformedStremioIDsAreRejected(id: String) {
    #expect(ContentID(stremioID: id) == nil)
}

@Test func contentIDsEncodeAsStrings() throws {
    let data = try JSONEncoder().encode([movie, episode])
    #expect(String(decoding: data, as: UTF8.self) == #"["tt0133093","tt0898266:9:17"]"#)
    #expect(try JSONDecoder().decode([ContentID].self, from: data) == [movie, episode])
}
