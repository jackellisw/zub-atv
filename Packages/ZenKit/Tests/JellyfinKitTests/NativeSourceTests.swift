import Foundation
import Testing
import ZenCore
import ZenPlayer
@testable import JellyfinKit

// The native form of a source: the file itself for MP4, else Jellyfin's HLS remux asked to
// copy both streams. Dolby Vision fixtures come from `ZEN_DOLBY_VISION=1 ./make-media.sh` served by dv-up.sh.

private let connection = Connection(
    dialect: .jellyfin, baseURL: URL(string: "http://tv.local:8096")!, device: ClientDevice(name: "Living Room", id: "device-1", appVersion: "1.0"),
    token: "tok", session: .shared
)

private func info(_ name: String) throws -> PlaybackInfoResponseDTO {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Wire.decode(PlaybackInfoResponseDTO.self, from: Data(contentsOf: url))
}

private func source(_ info: PlaybackInfoResponseDTO) throws -> PlaybackSource {
    try connection.playbackSource(item: Wire.decode(ItemDTO.self, from: Data(#"{"Id":"item","Name":"M","Type":"Movie"}"#.utf8)), info: info, segments: [])
}

private func source(json: String) throws -> PlaybackSource {
    try source(Wire.decode(PlaybackInfoResponseDTO.self, from: Data(json.utf8)))
}

private func query(_ url: URL) -> [String: String] {
    Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
}

private let ranges = "SDR,HDR10,HDR10Plus,HLG,DOVI,DOVIWithHDR10,DOVIWithHDR10Plus,DOVIWithHLG,DOVIWithSDR"

@Test func mkvRemuxAsksForStreamCopyAndNothingElse() throws {
    let source = try source(info("playback_info_hdr_demo"))
    let native = try #require(source.native)
    #expect(native.delivery == .remux)
    let variant = try #require(native.variants.only)
    #expect(variant.audioIndex == 1)
    #expect(variant.url.path() == "/Videos/item/master.m3u8")
    guard case .server(_, let mediaSource, let session?) = source.origin else { Issue.record("no play session"); return }
    #expect(query(variant.url) == [
        "MediaSourceId": mediaSource, "PlaySessionId": session, "DeviceId": "device-1", "ApiKey": "tok",
        "VideoCodec": "hevc", "AudioCodec": "eac3", "AudioStreamIndex": "1", "SegmentContainer": "mp4",
        "AllowVideoStreamCopy": "true", "AllowAudioStreamCopy": "true", "EnableAutoStreamCopy": "true",
        "EnableAdaptiveBitrateStreaming": "false", "EnableTrickplay": "false", "SubtitleMethod": "Hls",
        "hevc-rangetype": ranges,
    ], "codecs are the file's own, and no bitrate, size, channel or burn-in limit can force an encode")
}

@Test func dolbyVisionFromJellyfinPlaysNatively() throws {
    for (fixture, range) in [
        ("playback_info_dolby_vision", DynamicRange.dolbyVision(profile: 8, compatibleWith: .hdr10)),
        ("playback_info_dolby_vision_p5", .dolbyVision(profile: 5, compatibleWith: nil)),
    ] {
        let source = try source(info(fixture))
        #expect(source.video?.range == range, "\(fixture)")
        let url = try #require(source.native?.variant(audio: 1)?.url)
        #expect(query(url)["hevc-rangetype"]?.split(separator: ",").contains("DOVI") == true, "Jellyfin keeps DV only when DOVI is listed")
        #expect(EngineChooser.rule(for: source, audioIndex: nil, subtitleIndex: nil, hdrEligible: true) == .native(audioIndex: 1))
        #expect(EngineChooser.rule(for: source, audioIndex: nil, subtitleIndex: 2, hdrEligible: true) == .native(audioIndex: 1), "SRT is a rendition")
    }
}

@Test func eachAudioTrackGetsItsOwnRemux() throws {
    let source = try source(info("playback_info_test_pattern"))
    let native = try #require(source.native)
    #expect(native.variants.map(\.audioIndex) == [1, 2])
    let urls = native.variants.map { query($0.url) }
    #expect(urls.map { $0["AudioCodec"] } == ["aac", "ac3"])
    #expect(urls.map { $0["AudioStreamIndex"] } == ["1", "2"])
    guard case .server(_, _, let session?) = source.origin else { Issue.record("no play session"); return }
    #expect(urls.map { $0["PlaySessionId"] } == [session, "\(session)-2"], "the default track keeps the session the stop report ends")
    #expect(native.subtitleOptions == [3, 4], "SRT and ASS both become WebVTT renditions, in server order")
    #expect(query(native.variants[0].url)["h264-rangetype"] == ranges)
}

@Test func sidecarsAreRenditionsAndTheRemuxUsesServerIndexes() throws {
    // Jellyfin 12.4 lists sidecars first (0, 1), so the file's audio is 3 on the server and 1 in the player.
    let source = try source(json: """
    {"MediaSources":[{"Id":"src","Container":"mkv","DefaultAudioStreamIndex":3,"MediaStreams":[
      {"Index":0,"Type":"Subtitle","Codec":"subrip","Language":"eng","IsExternal":true},
      {"Index":1,"Type":"Subtitle","Codec":"subrip","Language":"fra","IsExternal":true},
      {"Index":2,"Type":"Video","Codec":"h264","VideoRangeType":"SDR","IsExternal":false},
      {"Index":3,"Type":"Audio","Codec":"aac","Language":"eng","IsExternal":false}]}],
     "PlaySessionId":"ps"}
    """)
    let native = try #require(source.native)
    #expect(native.variants.map(\.audioIndex) == [1])
    #expect(query(native.variants[0].url)["AudioStreamIndex"] == "3")
    #expect(native.subtitleOptions == source.subtitles.map(\.index))
    #expect(native.subtitleOptions == [2, 3])
}

@Test func mp4PlaysAsTheFileItself() throws {
    let source = try source(json: """
    {"MediaSources":[{"Id":"src","Container":"mp4","DefaultAudioStreamIndex":1,"MediaStreams":[
      {"Index":0,"Type":"Video","Codec":"h264","VideoRangeType":"SDR"},
      {"Index":1,"Type":"Audio","Codec":"aac","Language":"eng"},
      {"Index":2,"Type":"Audio","Codec":"dts","Language":"eng"},
      {"Index":3,"Type":"Subtitle","Codec":"mov_text","Language":"eng"}]}],
     "PlaySessionId":"ps"}
    """)
    let native = try #require(source.native)
    #expect(native.delivery == .file)
    #expect(native.variants == [.init(audioIndex: 1, url: source.url)], "DTS has no native variant")
    #expect(native.audioOptions == [1, 2])
    #expect(native.subtitleOptions == [3])
}

@Test(arguments: [
    ("hevc", "DOVIWithEL", "eac3"),
    ("hevc", "DOVIInvalid", "eac3"),
    ("hevc", "DOVIWithHDR10", "truehd"),
    ("hevc", "HDR10", "dts"),
    ("vc1", "SDR", "ac3"),
    ("av1", "HDR10", "eac3"),
])
func nothingNativeWhenOnlyAnEncodeWouldPlay(video: String, range: String, audio: String) throws {
    let source = try source(json: """
    {"MediaSources":[{"Id":"src","Container":"mkv","MediaStreams":[
      {"Index":0,"Type":"Video","Codec":"\(video)","VideoRangeType":"\(range)"},
      {"Index":1,"Type":"Audio","Codec":"\(audio)"}]}],"PlaySessionId":"ps"}
    """)
    #expect(source.native == nil)
}

@Test func unknownRangeIsCopiedWithoutListingRanges() throws {
    let source = try source(json: """
    {"MediaSources":[{"Id":"src","Container":"avi","MediaStreams":[
      {"Index":0,"Type":"Video","Codec":"h264","VideoRangeType":"Unknown"},{"Index":1,"Type":"Audio","Codec":"ac3"}]}],"PlaySessionId":"ps"}
    """)
    let url = try #require(source.native?.variant(audio: 1)?.url)
    #expect(query(url)["h264-rangetype"] == nil, "a listed range that misses the file's Unknown would force an encode")
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
