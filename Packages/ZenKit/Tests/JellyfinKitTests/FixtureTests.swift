import Foundation
import Testing
import ZenCore
@testable import JellyfinKit

// Parsing against responses recorded from the test server by scripts/test-server/capture-fixtures.py.

private func fixture<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Wire.decode(T.self, from: Data(contentsOf: url))
}

private func json<T: Decodable>(_ text: String, as type: T.Type = T.self) throws -> T {
    try Wire.decode(T.self, from: Data(text.utf8))
}

private let device = ClientDevice(name: "Living Room", id: "device-1", appVersion: "1.0")
private let connection = Connection(dialect: .jellyfin, baseURL: URL(string: "http://tv.local:8096")!, device: device, token: "tok", session: .shared)

private func items(_ name: String, library: ItemID? = nil) throws -> [MediaItem] {
    try fixture(name, as: QueryResultDTO<ItemDTO>.self).Items.compactMap { $0.mediaItem(library: library) }
}

private func playback(_ slug: String) throws -> PlaybackSource {
    try connection.playbackSource(
        item: fixture("item_\(slug)"), info: fixture("playback_info_\(slug)"),
        segments: fixture("media_segments_\(slug)", as: QueryResultDTO<MediaSegmentDTO>.self).Items
    )
}

@Test func librariesKeepMoviesAndShows() throws {
    let libraries = try fixture("user_views", as: QueryResultDTO<ItemDTO>.self).Items.compactMap(\.library)
    #expect(libraries.map(\.name) == ["Movies", "Shows"])
    #expect(libraries.map(\.kind) == [.movies, .shows])
}

@Test func librariesDropCollectionsBooksAndMusic() throws {
    let views: QueryResultDTO<ItemDTO> = try json("""
    {"Items":[
     {"Id":"m","Name":"Movies","Type":"CollectionFolder","CollectionType":"movies"},
     {"Id":"t","Name":"TV Shows","Type":"CollectionFolder","CollectionType":"tvshows"},
     {"Id":"c","Name":"Collections","Type":"CollectionFolder","CollectionType":"boxsets"},
     {"Id":"b","Name":"Books","Type":"CollectionFolder","CollectionType":"books"},
     {"Id":"a","Name":"Audiobooks","Type":"CollectionFolder","CollectionType":"books"},
     {"Id":"u","Name":"Music","Type":"CollectionFolder","CollectionType":"music"},
     {"Id":"p","Name":"Playlists","Type":"ManualPlaylistsFolder","CollectionType":"playlists"},
     {"Id":"x","Name":"Mixed","Type":"CollectionFolder"}
    ],"TotalRecordCount":8}
    """)
    let libraries = views.Items.compactMap(\.library)
    #expect(libraries.map(\.id) == ["m", "t"])
    #expect(libraries.map(\.kind) == [.movies, .shows])
}

@Test func moviesParseIntoRows() throws {
    let movies = try items("items_movies", library: "lib")
    #expect(movies.count == 3)
    let pattern = try #require(movies.first { $0.name == "Test Pattern" })
    #expect(pattern.kind == .movie)
    #expect(pattern.library == "lib")
    #expect(pattern.placement == .standalone)
    #expect(pattern.runtime.map { abs($0 - 180) < 1 } == true)
    #expect(pattern.year == 2020)
    #expect(pattern.etag != nil)
    #expect(pattern.dateAdded != nil)
    #expect(pattern.images.ref(.primary, of: pattern.id) != nil)
}

@Test func episodesCarryPlacementAndSeriesArtwork() throws {
    let rows = try items("items_tvshows")
    #expect(rows.filter { $0.kind == .series }.count == 2)
    #expect(rows.filter { $0.kind == .season }.count == 3)
    #expect(rows.filter { $0.kind == .episode }.count == 7)

    let series = try #require(rows.first { $0.name == "Test Show" })
    let pilot = try #require(rows.first { $0.name == "Pilot" })
    let episode = try #require(pilot.episode)
    #expect(episode.seriesID == series.id)
    #expect(episode.seriesName == "Test Show")
    #expect(episode.season == 1)
    #expect(episode.number == 1)
    #expect(episode.seasonID != nil)
    #expect(pilot.images.ref(.backdrop, of: pilot.id)?.item == series.id)
    #expect(pilot.images.ref(.primary, of: pilot.id)?.item == pilot.id)
    #expect(pilot.userData.played)

    let season = try #require(rows.first { $0.kind == .season && $0.name == "Season 2" })
    #expect(season.placement == .season(seriesID: series.id, number: 2))
    #expect(season.images.ref(.primary, of: season.id)?.item == series.id)
}

@Test func parentArtworkFallsBackPerKind() throws {
    let item: ItemDTO = try json("""
    {"Id":"e1","Name":"Ep","Type":"Episode","SeriesId":"s1","SeriesName":"Show","ImageTags":{"Primary":"own"},
     "SeriesPrimaryImageTag":"sp","ParentBackdropItemId":"s1","ParentBackdropImageTags":["sb"],
     "ParentLogoItemId":"s1","ParentLogoImageTag":"sl","ParentThumbItemId":"s1","ParentThumbImageTag":"st"}
    """)
    let images = try #require(item.mediaItem()).images
    #expect(images.ref(.primary, of: "e1") == ImageRef(item: "e1", kind: .primary, tag: "own"))
    #expect(images.parentTags[.primary] == ImageRef(item: "s1", kind: .primary, tag: "sp"))
    #expect(images.ref(.backdrop, of: "e1") == ImageRef(item: "s1", kind: .backdrop, tag: "sb"))
    #expect(images.ref(.logo, of: "e1") == ImageRef(item: "s1", kind: .logo, tag: "sl"))
    #expect(images.ref(.thumb, of: "e1") == ImageRef(item: "s1", kind: .thumb, tag: "st"))
}

@Test func fingerprintsCarryEtagAndUserData() throws {
    let rows = try fixture("fingerprints_tvshows", as: QueryResultDTO<ItemDTO>.self).Items.map(\.fingerprint)
    #expect(rows.count == 12)
    #expect(rows.allSatisfy { $0.etag != nil })
    #expect(rows.filter(\.userData.played).count == 2)
}

@Test func nextUpAndChildrenKeepServerOrder() throws {
    #expect(try items("next_up").map(\.kind) == [.episode, .episode])
    #expect(try items("seasons").map(\.name) == ["Season 1", "Season 2"])
    #expect(try items("episodes").compactMap(\.episode?.number) == [1, 2, 3])
}

@Test func testPatternPlaybackSource() throws {
    let source = try playback("test_pattern")
    let query = try #require(URLComponents(url: source.url, resolvingAgainstBaseURL: false)?.queryItems)
    #expect(source.url.path() == "/Videos/cec1200f21ca9a94edc56a72b86ee97d/stream")
    #expect(query.contains(URLQueryItem(name: "static", value: "true")))
    #expect(query.contains(URLQueryItem(name: "ApiKey", value: "tok")))
    guard case .server(let item, let mediaSource, let session) = source.origin else { Issue.record("not a server origin"); return }
    #expect(item == "cec1200f21ca9a94edc56a72b86ee97d")
    #expect(mediaSource == "cec1200f21ca9a94edc56a72b86ee97d")
    #expect(session != nil)

    #expect(source.seriesID == nil, "a movie belongs to no series")
    #expect(source.container == "mkv")
    #expect(source.video?.range == .sdr)
    #expect(source.video?.width == 1920)
    #expect(source.audio.map(\.index) == [1, 2])
    #expect(source.audio.map(\.language) == ["eng", "fra"])
    #expect(source.audio.map(\.isDefault) == [true, false])
    #expect(source.audio.map(\.channels) == [2, 6])
    #expect(source.subtitles.map(\.index) == [3, 4])
    #expect(source.subtitles.map(\.codec) == ["subrip", "ass"])
    #expect(source.subtitles.allSatisfy { $0.externalURL == nil }, "embedded subtitles are read from the file")
    #expect(source.chapters.count == 6)
    #expect(source.chapters[1].start == 30)
    #expect(source.segments.isEmpty)
    #expect(source.startPosition == 0)
    #expect(source.fileSize == 71_078_272)

    let trickplay = try #require(source.trickplay)
    #expect((trickplay.thumbnailWidth, trickplay.columns, trickplay.rows, trickplay.interval) == (320, 10, 10, 10))
    #expect(trickplay.sheetURLTemplate.contains("/Videos/cec1200f21ca9a94edc56a72b86ee97d/Trickplay/320/{sheet}.jpg?"))
    #expect(trickplay.sheetURL(1)?.absoluteString.contains("/Trickplay/320/1.jpg?ApiKey=tok&mediaSourceId=") == true)
}

@Test func hdrDemoIsHDR10() throws {
    let source = try playback("hdr_demo")
    #expect(source.video?.range == .hdr10)
    #expect(source.video?.bitDepth == 10)
    #expect(source.video?.codec == "hevc")
}

@Test(arguments: [
    ("SDR", nil, nil, DynamicRange.sdr),
    ("HDR10", nil, nil, .hdr10),
    ("HDR10Plus", nil, nil, .hdr10Plus),
    ("HLG", nil, nil, .hlg),
    ("DOVI", 5, nil, .dolbyVision(profile: 5, compatibleWith: nil)),
    ("DOVIWithHDR10", 8, nil, .dolbyVision(profile: 8, compatibleWith: .hdr10)),
    ("DOVIWithHLG", 8, nil, .dolbyVision(profile: 8, compatibleWith: .hlg)),
    ("DOVIWithSDR", 8, nil, .dolbyVision(profile: 8, compatibleWith: .sdr)),
    ("DOVIWithEL", 7, nil, .dolbyVision(profile: 7, compatibleWith: .hdr10)),
    ("DOVIInvalid", nil, "smpte2084", .hdr10),
    ("Unknown", nil, nil, .sdr),
] as [(String, Int?, String?, DynamicRange)])
func videoRangeTypeMapsToDynamicRange(type: String, profile: Int?, transfer: String?, expected: DynamicRange) throws {
    let stream = MediaStreamDTO(Index: 0, Type: "Video", VideoRangeType: type, ColorTransfer: transfer, DvProfile: profile)
    #expect(stream.range == expected)
}

@Test func sidecarSubtitlesGetAKeyedURL() throws {
    let stream: MediaStreamDTO = try json("""
    {"Index":5,"Type":"Subtitle","Codec":"subrip","Language":"spa","IsExternal":true,"IsForced":true,
     "DeliveryUrl":"/Videos/x/y/Subtitles/5/0/Stream.srt?ApiKey=other"}
    """)
    let info = PlaybackInfoResponseDTO(
        MediaSources: [MediaSourceDTO(Id: "src", DefaultSubtitleStreamIndex: -1, MediaStreams: [stream])], PlaySessionId: "ps"
    )
    let source = try connection.playbackSource(item: try json(#"{"Id":"item","Name":"M","Type":"Movie"}"#), info: info, segments: [])
    let track = try #require(source.subtitles.first)
    #expect(track.externalURL?.absoluteString == "http://tv.local:8096/Videos/item/src/Subtitles/5/0/Stream.srt?ApiKey=tok")
    #expect(track.isForced)
    #expect(!track.isDefault)
}

@Test func embeddedStreamsKeepTheirFileIndexWhenSidecarsArePresent() throws {
    // Jellyfin 12.4 for an episode with two sidecar SRTs: the sidecars take 0 and 1 and the
    // file's video and audio (0 and 1 in the file) are listed as 2 and 3.
    let info: PlaybackInfoResponseDTO = try json("""
    {"MediaSources":[{"Id":"src","DefaultAudioStreamIndex":3,"DefaultSubtitleStreamIndex":0,"MediaStreams":[
      {"Index":0,"Type":"Subtitle","Codec":"subrip","Language":"eng","IsExternal":true,"DisplayTitle":"English - SUBRIP - External"},
      {"Index":1,"Type":"Subtitle","Codec":"subrip","Language":"fra","IsExternal":true,"DisplayTitle":"French - SUBRIP - External"},
      {"Index":2,"Type":"Video","Codec":"h264","IsExternal":false},
      {"Index":3,"Type":"Audio","Codec":"aac","Language":"eng","Channels":2,"IsExternal":false,"DisplayTitle":"English - AAC - Stereo"}]}],
     "PlaySessionId":"ps"}
    """)
    let source = try connection.playbackSource(item: try json(#"{"Id":"item","Name":"E","Type":"Episode"}"#), info: info, segments: [])
    #expect(source.audio.map(\.index) == [1], "mpv selects the file's audio stream 1")
    #expect(source.audio.map(\.isDefault) == [true])
    #expect(source.audio.map(\.title) == [nil], "no title of its own")
    #expect(source.subtitles.map(\.index) == [2, 3], "sidecars come after the file's streams")
    #expect(source.subtitles.map(\.isDefault) == [true, false])
    #expect(source.subtitles.map { $0.externalURL?.path() } == [
        "/Videos/item/src/Subtitles/0/0/Stream.srt", "/Videos/item/src/Subtitles/1/0/Stream.srt",
    ], "the server's own numbering in its subtitle URLs")
}

@Test func noMediaSourceIsAnError() throws {
    let info = PlaybackInfoResponseDTO(MediaSources: [], PlaySessionId: nil, ErrorCode: "NoCompatibleStream")
    #expect(throws: MediaBrowserError.noDirectPlaySource("NoCompatibleStream")) {
        try connection.playbackSource(item: try json(#"{"Id":"i","Type":"Movie"}"#), info: info, segments: [])
    }
}

@Test func segmentsMapEveryKnownType() throws {
    let result: QueryResultDTO<MediaSegmentDTO> = try json("""
    {"Items":[{"Type":"Outro","StartTicks":5000000000,"EndTicks":6000000000},
              {"Type":"Intro","StartTicks":100000000,"EndTicks":900000000},
              {"Type":"Recap","StartTicks":0,"EndTicks":1},{"Type":"Preview","StartTicks":0,"EndTicks":1},
              {"Type":"Commercial","StartTicks":0,"EndTicks":1},{"Type":"Unknown","StartTicks":0,"EndTicks":1}]}
    """)
    let segments = result.Items.compactMap(\.segment)
    #expect(Set(segments.map(\.kind)) == [.intro, .outro, .recap, .preview, .commercial])
    #expect(segments[1] == MediaSegment(kind: .intro, start: 10, end: 90))
}

@Test func datesWithSevenFractionalDigitsParse() throws {
    let date = try #require(Wire.parseDate("2026-12-07T22:40:34.2050606Z"))
    #expect(abs(date.timeIntervalSince1970 - 1_796_683_234.205) < 0.001)
    #expect(Wire.parseDate("2023-01-01T00:00:00Z") != nil)
    #expect(Wire.parseDate("2023-01-01T00:00:00.5+01:00") != nil)
}

@Test func authorizationHeaderUsesMediaBrowserScheme() {
    var signedIn = connection
    signedIn.device.name = "Tom's \"TV\", upstairs"
    #expect(signedIn.authorization ==
        #"MediaBrowser Client="Zen Media", Device="Tom%27s %22TV%22%2C upstairs", DeviceId="device-1", Version="1.0", Token="tok""#)
    signedIn.token = nil
    #expect(!signedIn.authorization.contains("Token"))
}

@Test(arguments: [
    ("192.168.1.10", ["http://192.168.1.10:8096", "https://192.168.1.10"]),
    ("  nas.local:8920/ ", ["http://nas.local:8920"]),
    ("http://nas.local", ["http://nas.local:8096", "http://nas.local"]),
    ("https://media.example.com/jellyfin/", ["https://media.example.com/jellyfin", "https://media.example.com:8920/jellyfin"]),
    ("HTTP://Box:9000", ["http://Box:9000"]),
    ("ftp://box", []),
    ("", []),
])
func typedAddressesBecomeCandidateURLs(text: String, expected: [String]) {
    #expect(SignInCore.candidates(for: text).map(\.absoluteString) == expected)
}

@Test func imageURLsCarryTagAndWidthButNoToken() {
    let account = Account(kind: .jellyfin, server: "s", serverName: "S", baseURL: URL(string: "http://tv.local:8096")!, user: "u", userName: "U", token: "tok")
    let server = JellyfinServer(account: account, device: device)
    let url = server.imageURL(ImageRef(item: "abc", kind: .backdrop, tag: "t1"), maxWidth: 1920)
    #expect(url.absoluteString == "http://tv.local:8096/Items/abc/Images/Backdrop?maxWidth=1920&quality=96&tag=t1")
}

@Test func signInResponsesDecode() throws {
    let auth: AuthenticationResultDTO = try fixture("authenticate_by_name")
    #expect(auth.User.Name == "zen")
    #expect(auth.ServerId == "a275f834c83c4f3eba2ac16fa07fb906")
    let quickConnect: QuickConnectResultDTO = try fixture("quick_connect_initiate")
    #expect(quickConnect.Code.count == 6)
    #expect(!quickConnect.Authenticated)
    let info: PublicSystemInfoDTO = try fixture("system_info_public")
    #expect(info.Version?.hasPrefix("12.") == true)
}

@Test(.enabled(if: canBroadcast, "needs a network that carries UDP broadcast")) func discoveryReportsEachServerOnceThenTimesOut() async throws {
    let responder = try FakeDiscoveryResponder()
    defer { responder.stop() }
    let start = ContinuousClock.now
    var events: [DiscoveryEvent] = []
    for await event in JellyfinSignIn.discover(timeout: .seconds(1)) { events.append(event) }
    let fake = DiscoveredServer(id: "fake-server", name: "Fake", url: URL(string: "http://192.0.2.1:8096")!, kind: .jellyfin)
    #expect(events.filter { $0 == .found(fake) }.count == 1)
    #expect(events.last == .timedOut)
    #expect(ContinuousClock.now - start < .seconds(3))
}

/// Whether this machine can send a UDP broadcast at all. GitHub's macOS runners cannot, so the
/// discovery tests run only where a broadcast can leave the socket.
private let canBroadcast: Bool = {
    let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var on: Int32 = 1
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = in_port_t(9).bigEndian // discard
    address.sin_addr.s_addr = INADDR_BROADCAST
    guard setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else { return false }
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            sendto(fd, nil, 0, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
        }
    }
}()

/// Answers Jellyfin's probe on UDP 7359 twice per request, to prove the client dedupes.
private final class FakeDiscoveryResponder: Sendable {
    private let fd: Int32
    private let loop: Task<Void, Never>

    init() throws {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(7359).bigEndian
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        try #require(bound == 0, "bind 7359: \(String(cString: strerror(errno)))")
        var wait = timeval(tv_sec: 0, tv_usec: 100_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        self.fd = fd
        loop = Task.detached {
            let reply = Array(#"{"Address":"http://192.0.2.1:8096","Id":"fake-server","Name":"Fake","EndpointAddress":null}"#.utf8)
            var buffer = [UInt8](repeating: 0, count: 512)
            while !Task.isCancelled {
                var from = sockaddr_storage()
                var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
                let count = withUnsafeMutablePointer(to: &from) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buffer, buffer.count, 0, $0, &length) }
                }
                guard count > 0, String(decoding: buffer[..<count], as: UTF8.self).contains("JellyfinServer") else { continue }
                for _ in 0..<2 {
                    _ = withUnsafePointer(to: &from) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sendto(fd, reply, reply.count, 0, $0, length) }
                    }
                }
            }
        }
    }

    func stop() {
        loop.cancel()
        close(fd)
    }
}
