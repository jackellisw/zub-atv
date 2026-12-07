import Foundation
import Testing
import ZenCore
@testable import AddonKit

private let pilot = ContentID.episode(imdb: "tt0903747", season: 1, episode: 1)

private func torrentio() throws -> InstalledAddon {
    try addon("manifest_torrentio_torbox", at: "https://torrentio.strem.fun/torbox=TBKEY/manifest.json")
}

@Test func torrentioStreamsKeepOrderAndDisplayFields() throws {
    let streams = try playable("streams_torrentio_torbox", from: torrentio())
    #expect(streams.map(\.name) == ["[TB+] Torrentio\n4k DV | HDR", "[TB+] Torrentio\n1080p", "[TB download] Torrentio\n720p"])
    let best = try #require(streams.first)
    #expect(best.addonID == "com.stremio.torrentio.addon")
    #expect(best.addonName == "Torrentio TB")
    #expect(best.url.host == "torrentio.strem.fun")
    #expect(best.details?.hasPrefix("The.Matrix.1999.2160p") == true) // Torrentio sends `title`, not `description`
    #expect(best.filename == "The.Matrix.1999.2160p.UHD.BluRay.x265.DV.HDR.TrueHD.7.1.Atmos.mkv")
    #expect(best.bingeGroup == "torrentio|4k|BluRay|DV|HDR|10bit|TrueHD")
    #expect(best.requestHeaders.isEmpty)
    #expect(!best.notWebReady)
}

@Test func onlyHTTPLinksArePlayable() throws {
    let comet = InstalledAddon(manifestURL: URL(string: "https://comet.example/manifest.json")!, manifest: try manifest("manifest_torrentio_torbox"))
    let streams = try playable("streams_comet_mixed", from: comet)
    // Dropped: infoHash torrent, ytId, externalUrl, ftp url, a url that is not a string, a non-object entry.
    #expect(streams.map(\.name) == ["[TB⚡] Comet 2160p", "[TB⚡] Comet 720p"])
    #expect(streams.map { $0.url.scheme } == ["https", "http"])
    #expect(streams[0].videoSize == 7_742_000_000)
    #expect(streams[1].videoSize == nil) // the addon sent a string
}

@Test(arguments: [
    "streams_helloworld_nightofthelivingdead", // infoHash only
    "streams_helloworld_arizonakid", // ytId
    "streams_publicdomain_nightofthelivingdead", // infoHash only
    "streams_bettermetadata", // externalUrl info cards
])
func recordedResponsesWithoutWebLinksYieldNothing(name: String) throws {
    let hello = try addon("manifest_helloworld", at: "https://addon-helloworld.vercel.app")
    #expect(try playable(name, from: hello).isEmpty)
}

@Test func recordedHelloWorldURLStreamIsKept() throws {
    let hello = try addon("manifest_helloworld", at: "https://addon-helloworld.vercel.app")
    let streams = try playable("streams_helloworld_bigbuckbunny", from: hello)
    #expect(streams.map(\.name) == ["Big Buck Bunny"])
    #expect(streams.first?.url.scheme == "http")
}

@Test func proxyRequestHeadersBecomePlayerHeaders() throws {
    let mediaFusion = InstalledAddon(manifestURL: URL(string: "https://mediafusion.example/SECRET/manifest.json")!, manifest: try manifest("manifest_torrentio_torbox"))
    let stream = try #require(try playable("streams_mediafusion_proxy", from: mediaFusion).first)
    #expect(stream.requestHeaders == ["User-Agent": "MediaFusion/5.0", "Referer": "https://mediafusion.example/"])
    #expect(stream.notWebReady)

    let source = stream.playbackSource(for: pilot, title: "Pilot", startPosition: 42)
    #expect(source.url == stream.url)
    #expect(source.headers == stream.requestHeaders)
    #expect(source.origin == .addon(addonID: "com.stremio.torrentio.addon", contentID: "tt0903747:1:1"))
    #expect(source.title == "Pilot")
    #expect(source.seriesID == "tt0903747", "episodes are remembered per show")
    #expect(source.fileSize == 10_093_173_145)
    #expect(source.container == "mkv")
    #expect(source.startPosition == 42)
}

@Test func playbackOriginLeadsBackToTheContentID() throws {
    let stream = try #require(try playable("streams_torrentio_torbox", from: torrentio()).first)
    guard case .addon(_, let id) = stream.playbackSource(for: pilot, title: "Pilot").origin else {
        Issue.record("expected an addon origin"); return
    }
    #expect(ContentID(stremioID: id) == pilot)
}

// MARK: - Quality

@Test func qualityFromTorrentioStreams() throws {
    let streams = try playable("streams_torrentio_torbox", from: torrentio())
    let q = streams.map(\.quality)
    #expect(q[0] == StreamQuality(resolution: .p2160, ranges: [.dolbyVision, .hdr], codec: .hevc, size: 58_310_000_000))
    #expect(q[1] == StreamQuality(resolution: .p1080, codec: .avc, size: 1_800_000_000))
    #expect(q[2] == StreamQuality(resolution: .p720, codec: .avc, size: 900_000_000))
}

@Test func videoSizeWinsOverSizeInText() throws {
    let comet = InstalledAddon(manifestURL: URL(string: "https://comet.example/manifest.json")!, manifest: try manifest("manifest_torrentio_torbox"))
    let streams = try playable("streams_comet_mixed", from: comet)
    #expect(streams[0].quality == StreamQuality(resolution: .p2160, ranges: [.hdr10Plus], codec: .hevc, size: 7_742_000_000))
    #expect(streams[1].quality == StreamQuality(resolution: .p720, codec: .av1, size: 650_000_000))
}

@Test(arguments: [
    ("MediaFusion 4K\n🎥 2160p DV HDR10 H.265", StreamQuality(resolution: .p2160, ranges: [.dolbyVision, .hdr], codec: .hevc)),
    ("Dolby Vision 1080p AV1", StreamQuality(resolution: .p1080, ranges: [.dolbyVision], codec: .av1)),
    ("Movie.1999.1080i.HDTV.MPEG2", StreamQuality(resolution: .p1080)),
    ("UHD BluRay HDR10Plus x265", StreamQuality(resolution: .p2160, ranges: [.hdr10Plus], codec: .hevc)),
    // No false positives inside other words: DVDRip is not DV, SDR is neither HDR nor SD.
    ("Movie.1999.DVDRip.XviD SDR", StreamQuality()),
    ("Show S01E01 480p", StreamQuality(resolution: .p480)),
    ("Movie 1,4 GB", StreamQuality(size: 1_400_000_000)),
])
func qualityParsing(text: String, expected: StreamQuality) {
    #expect(StreamQuality(parsing: text) == expected)
}

@Test func qualityLabelListsWhatWasFound() {
    let q = StreamQuality(resolution: .p2160, ranges: [.dolbyVision, .hdr], codec: .hevc, size: 58_310_000_000)
    #expect(q.label == "2160p · DV · HDR · HEVC · 58.31 GB")
    #expect(StreamQuality().label == "")
}
