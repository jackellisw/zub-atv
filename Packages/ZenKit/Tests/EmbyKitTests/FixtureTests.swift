import Foundation
import Testing
import ZenCore
@testable import EmbyKit

// Parsing against responses recorded from the Emby test server by scripts/test-server/capture-emby-fixtures.py.

private func fixture<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Wire.decode(T.self, from: Data(contentsOf: url))
}

private func json<T: Decodable>(_ text: String, as type: T.Type = T.self) throws -> T {
    try Wire.decode(T.self, from: Data(text.utf8))
}

private let device = ClientDevice(name: "Living Room", id: "device-1", appVersion: "1.0")
private let connection = Connection(dialect: .emby, baseURL: URL(string: "http://tv.local:8096")!, device: device, token: "tok", session: .shared)

private func items(_ name: String, library: ItemID? = nil) throws -> [MediaItem] {
    try fixture(name, as: QueryResultDTO<ItemDTO>.self).Items.compactMap { $0.mediaItem(library: library) }
}

private func playback(_ slug: String) throws -> PlaybackSource {
    try connection.playbackSource(item: fixture("item_\(slug)"), info: fixture("playback_info_\(slug)"), segments: [])
}

@Test func librariesKeepMoviesAndShows() throws {
    let libraries = try fixture("user_views", as: QueryResultDTO<ItemDTO>.self).Items.compactMap(\.library)
    #expect(libraries.map(\.name) == ["Movies", "Shows"])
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
    #expect(pattern.premiereDate != nil)
    #expect(pattern.etag != nil)
    #expect(pattern.dateAdded != nil)
    #expect(pattern.images.ref(.primary, of: pattern.id)?.item == pattern.id)
    #expect(pattern.images.ref(.backdrop, of: pattern.id)?.item == pattern.id)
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

@Test func fingerprintsCarryEtagAndUserData() throws {
    let rows = try fixture("fingerprints_tvshows", as: QueryResultDTO<ItemDTO>.self).Items.map(\.fingerprint)
    #expect(rows.count == 12)
    #expect(rows.allSatisfy { $0.etag != nil })
    #expect(rows.filter(\.userData.played).count == 2)
}

@Test func nextUpAndChildrenKeepServerOrder() throws {
    #expect(try items("next_up").map(\.name).sorted() == ["Continuation", "Second Light"])
    #expect(try items("seasons").map(\.name) == ["Season 1", "Season 2"])
    #expect(try items("episodes").compactMap(\.episode?.number) == [1, 2, 3])
}

@Test func testPatternPlaybackSource() throws {
    let source = try playback("test_pattern")
    let query = try #require(URLComponents(url: source.url, resolvingAgainstBaseURL: false)?.queryItems)
    let item = ItemID(rawValue: try fixture("item_test_pattern", as: ItemDTO.self).Id)
    #expect(source.url.path() == "/Videos/\(item)/stream")
    #expect(query.contains(URLQueryItem(name: "static", value: "true")))
    #expect(query.contains(URLQueryItem(name: "api_key", value: "tok")), "Emby rejects ApiKey")
    #expect(!query.contains { $0.name == "ApiKey" })
    guard case .server(let origin, let mediaSource, let session) = source.origin else { Issue.record("not a server origin"); return }
    #expect(origin == item)
    #expect(mediaSource == "mediasource_\(item)")
    #expect(query.contains(URLQueryItem(name: "mediaSourceId", value: mediaSource)))
    #expect(session != nil)

    #expect(source.container == "mkv")
    #expect(source.video?.range == .sdr)
    #expect(source.video?.width == 1920)
    #expect(source.audio.map(\.index) == [1, 2])
    #expect(source.audio.map(\.language) == ["eng", "fre"])
    #expect(source.audio.map(\.isDefault) == [true, false])
    #expect(source.audio.map(\.channels) == [2, 6])
    #expect(source.subtitles.map(\.index) == [3, 4])
    #expect(source.subtitles.map(\.codec) == ["subrip", "ass"])
    #expect(source.subtitles.allSatisfy { $0.externalURL == nil }, "embedded subtitles are read from the file")
    #expect(source.chapters.count == 6)
    #expect(source.chapters[1].start == 30)
    #expect(source.segments.isEmpty)
    #expect(source.trickplay == nil, "Emby's BIF thumbnails do not fit tile sheets")
    #expect(source.startPosition == 0)
    #expect(source.fileSize == 71_078_272)
}

@Test func hdrDemoIsHDR10() throws {
    let source = try playback("hdr_demo")
    #expect(source.video?.range == .hdr10)
    #expect(source.video?.bitDepth == 10)
    #expect(source.video?.codec == "hevc")
    #expect(source.native == nil, "Emby's remux is unchecked, so mpv plays everything")
}

@Test(arguments: [
    ("None", nil, DynamicRange.sdr),
    ("Hdr10", "Hdr10", .hdr10),
    ("Hdr10Plus", "Hdr10Plus0", .hdr10Plus),
    ("HyperLogGamma", "HyperLogGamma", .hlg),
    ("DolbyVision", "DoviProfile50", .dolbyVision(profile: 5, compatibleWith: nil)),
    ("DolbyVision", "DoviProfile76", .dolbyVision(profile: 7, compatibleWith: .hdr10)),
    ("DolbyVision", "DoviProfile81", .dolbyVision(profile: 8, compatibleWith: .hdr10)),
    ("DolbyVision", "DoviProfile82", .dolbyVision(profile: 8, compatibleWith: .sdr)),
    ("DolbyVision", "DoviProfile84", .dolbyVision(profile: 8, compatibleWith: .hlg)),
    ("DolbyVision", nil, .dolbyVision(profile: 5, compatibleWith: nil)),
] as [(String, String?, DynamicRange)])
func extendedVideoTypeMapsToDynamicRange(type: String, subtype: String?, expected: DynamicRange) {
    let stream = MediaStreamDTO(Index: 0, Type: "Video", ExtendedVideoType: type, ExtendedVideoSubType: subtype)
    #expect(stream.range == expected)
}

@Test func chapterMarkersBecomeSkipSegments() throws {
    let item: ItemDTO = try json("""
    {"Id":"e1","Name":"Ep","Type":"Episode","RunTimeTicks":1200000000,"Chapters":[
     {"StartPositionTicks":0,"Name":"Chapter 1","MarkerType":"Chapter"},
     {"StartPositionTicks":50000000,"Name":"Intro","MarkerType":"IntroStart"},
     {"StartPositionTicks":150000000,"Name":"Intro End","MarkerType":"IntroEnd"},
     {"StartPositionTicks":600000000,"Name":"Chapter 2","MarkerType":"Chapter"},
     {"StartPositionTicks":1000000000,"Name":"Credits","MarkerType":"CreditsStart"}]}
    """)
    let info = PlaybackInfoResponseDTO(MediaSources: [MediaSourceDTO(Id: "mediasource_e1")], PlaySessionId: "ps")
    let source = try connection.playbackSource(item: item, info: info, segments: [])
    #expect(source.chapters == [Chapter(start: 0, name: "Chapter 1"), Chapter(start: 60, name: "Chapter 2")])
    #expect(source.segments == [MediaSegment(kind: .intro, start: 5, end: 15), MediaSegment(kind: .outro, start: 100, end: 120)])
}

@Test func anIntroWithoutAnEndIsNoSegment() throws {
    let chapters: [ChapterDTO] = try json(#"[{"StartPositionTicks":50000000,"MarkerType":"IntroStart"}]"#)
    #expect(chapters.markerSegments(runtime: 120).isEmpty)
    #expect(chapters.chapters.isEmpty)
}

@Test func imageURLsCarryTagAndWidthButNoToken() {
    let account = Account(kind: .emby, server: "s", serverName: "S", baseURL: URL(string: "http://tv.local:8096")!, user: "u", userName: "U", token: "tok")
    let url = EmbyServer(account: account, device: device).imageURL(ImageRef(item: "12", kind: .backdrop, tag: "t1"), maxWidth: 1920)
    #expect(url.absoluteString == "http://tv.local:8096/Items/12/Images/Backdrop?maxWidth=1920&quality=96&tag=t1")
}

@Test func signInResponsesDecode() throws {
    let auth: AuthenticationResultDTO = try fixture("authenticate_by_name")
    #expect(auth.User.Name == "zen")
    #expect(auth.ServerId != nil)
    let info: PublicSystemInfoDTO = try fixture("system_info_public")
    #expect(info.Version?.hasPrefix("4.") == true)
    #expect(info.ProductName == nil, "Emby names no product, which is how sign-in tells it from Jellyfin")
}

@Test(.enabled(if: canBroadcast, "needs a network that carries UDP broadcast")) func discoveryAsksForEmbyServers() async throws {
    let responder = try FakeDiscoveryResponder()
    defer { responder.stop() }
    var events: [DiscoveryEvent] = []
    for await event in EmbySignIn.discover(timeout: .seconds(1)) { events.append(event) }
    let fake = DiscoveredServer(id: "fake-emby", name: "Fake Emby", url: URL(string: "http://192.0.2.2:8096")!, kind: .emby)
    #expect(events.filter { $0 == .found(fake) }.count == 1)
    #expect(events.last == .timedOut)
}

@Test(.enabled(if: canBroadcast, "needs a network that carries UDP broadcast")) func findingServersLabelsEachWithItsKind() async throws {
    let responder = try FakeDiscoveryResponder()
    defer { responder.stop() }
    var events: [DiscoveryEvent] = []
    for await event in ServerFinder.discover(timeout: .seconds(1)) { events.append(event) }
    let fake = DiscoveredServer(id: "fake-emby", name: "Fake Emby", url: URL(string: "http://192.0.2.2:8096")!, kind: .emby)
    #expect(events.filter { $0 == .found(fake) }.count == 1)
    #expect(events.last == .timedOut)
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

/// Answers Emby's probe on UDP 7359 twice per request, and ignores Jellyfin's.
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
            let reply = Array(#"{"Address":"http://192.0.2.2:8096","Id":"fake-emby","Name":"Fake Emby"}"#.utf8)
            var buffer = [UInt8](repeating: 0, count: 512)
            while !Task.isCancelled {
                var from = sockaddr_storage()
                var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
                let count = withUnsafeMutablePointer(to: &from) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &buffer, buffer.count, 0, $0, &length) }
                }
                guard count > 0, String(decoding: buffer[..<count], as: UTF8.self).contains("EmbyServer") else { continue }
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
