import Foundation
import Testing
@testable import ZenPlayer

/// Jellyfin 12.4's master playlist for the profile 5 test file (scripts/test-server dv-up.sh),
/// shortened query strings: a dvh1 copy, an hvc1 copy at the same URI, and an H.264 encode.
private let profile5Master = """
#EXTM3U
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="English SRT - SUBRIP",DEFAULT=NO,FORCED=NO,AUTOSELECT=YES,URI="ea47/Subtitles/2/subtitles.m3u8?SegmentLength=30&ApiKey=k",LANGUAGE="eng"
#EXT-X-STREAM-INF:BANDWIDTH=640000,AVERAGE-BANDWIDTH=640000,VIDEO-RANGE=PQ,CODECS="dvh1.05.06,ec-3",RESOLUTION=3840x2160,FRAME-RATE=24,SUBTITLES="subs"
main.m3u8?MediaSourceId=ea47&ApiKey=k&VideoCodec=hevc&AudioCodec=copy&AllowVideoStreamCopy=true
#EXT-X-STREAM-INF:BANDWIDTH=640000,AVERAGE-BANDWIDTH=640000,VIDEO-RANGE=PQ,CODECS="hvc1.2.4.L150.B0,ec-3",RESOLUTION=3840x2160,FRAME-RATE=24,SUBTITLES="subs"
main.m3u8?MediaSourceId=ea47&ApiKey=k&VideoCodec=hevc&AudioCodec=copy&AllowVideoStreamCopy=true
#EXT-X-STREAM-INF:BANDWIDTH=640000,AVERAGE-BANDWIDTH=640000,VIDEO-RANGE=SDR,CODECS="avc1.424029,ec-3",RESOLUTION=3840x2160,FRAME-RATE=24,SUBTITLES="subs"
main.m3u8?MediaSourceId=ea47&ApiKey=k&VideoCodec=h264&AudioCodec=copy&AllowVideoStreamCopy=false

"""

private let base = URL(string: "http://tv.local:8096/Videos/ea47/master.m3u8?MediaSourceId=ea47&ApiKey=k")!

@Test func onlyTheFirstStreamCopyVariantSurvives() {
    let lines = CopyOnlyMaster.trim(profile5Master, base: base).components(separatedBy: "\n")
    let variants = lines.filter { $0.hasPrefix("#EXT-X-STREAM-INF") }
    #expect(variants.count == 1)
    #expect(variants.first?.contains(#"CODECS="dvh1.05.06,ec-3""#) == true, "the spec-compliant Dolby Vision entry")
    #expect(!lines.contains { $0.contains("AllowVideoStreamCopy=false") }, "no variant the server would encode")
    #expect(lines.contains("http://tv.local:8096/Videos/ea47/main.m3u8?MediaSourceId=ea47&ApiKey=k&VideoCodec=hevc&AudioCodec=copy&AllowVideoStreamCopy=true"))
}

@Test func theFirstVariantIsTheCopy() {
    let trimmed = CopyOnlyMaster.trim(profile5Master, base: base)
    #expect(CopyOnlyMaster.firstVariant(trimmed)?.absoluteString
        == "http://tv.local:8096/Videos/ea47/main.m3u8?MediaSourceId=ea47&ApiKey=k&VideoCodec=hevc&AudioCodec=copy&AllowVideoStreamCopy=true")
    #expect(CopyOnlyMaster.firstVariant("#EXTM3U\n") == nil)
}

@Test func renditionURIsBecomeAbsolute() {
    let trimmed = CopyOnlyMaster.trim(profile5Master, base: base)
    #expect(trimmed.contains(#"URI="http://tv.local:8096/Videos/ea47/ea47/Subtitles/2/subtitles.m3u8?SegmentLength=30&ApiKey=k""#))
    #expect(trimmed.hasPrefix("#EXTM3U\n#EXT-X-MEDIA:TYPE=SUBTITLES"))
}

@Test func aMasterWithNothingToCutKeepsItsVariant() {
    let sdr = """
    #EXTM3U
    #EXT-X-STREAM-INF:BANDWIDTH=256000,VIDEO-RANGE=SDR,CODECS="avc1.640028,mp4a.40.2"
    main.m3u8?VideoCodec=h264&AllowVideoStreamCopy=true
    """
    #expect(CopyOnlyMaster.trim(sdr, base: base).components(separatedBy: "\n") == [
        "#EXTM3U", #"#EXT-X-STREAM-INF:BANDWIDTH=256000,VIDEO-RANGE=SDR,CODECS="avc1.640028,mp4a.40.2""#,
        "http://tv.local:8096/Videos/ea47/main.m3u8?VideoCodec=h264&AllowVideoStreamCopy=true",
    ])
}
