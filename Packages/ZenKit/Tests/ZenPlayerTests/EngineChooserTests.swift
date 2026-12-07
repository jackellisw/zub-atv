import Foundation
import Testing
import ZenCore
@testable import ZenPlayer

private func source(
    codec: String = "hevc", range: DynamicRange = .dolbyVision(profile: 8, compatibleWith: .hdr10),
    audio: [AudioTrack] = [AudioTrack(index: 1, language: "eng", codec: "eac3", isDefault: true)],
    subtitles: [SubtitleTrack] = []
) -> PlaybackSource {
    PlaybackSource(
        url: URL(string: "http://server/video.mkv")!, origin: .addon(addonID: "test", contentID: "1"), title: "Test",
        video: VideoTrack(codec: codec, width: 3840, height: 2160, frameRate: 23.976, range: range),
        audio: audio, subtitles: subtitles
    )
}

private func rule(_ s: PlaybackSource, audio: Int? = nil, subtitle: Int? = nil, hdrEligible: Bool = true) -> EngineRule {
    EngineChooser.rule(for: s, audioIndex: audio, subtitleIndex: subtitle, hdrEligible: hdrEligible)
}

@Test func dolbyVisionProfilesAppleCanShowGoNative() {
    #expect(rule(source(range: .dolbyVision(profile: 8, compatibleWith: .hdr10))) == .native(audioIndex: 1))
    #expect(rule(source(range: .dolbyVision(profile: 8, compatibleWith: .hlg))) == .native(audioIndex: 1))
    #expect(rule(source(range: .dolbyVision(profile: 5, compatibleWith: nil))) == .native(audioIndex: 1))
}

@Test func everythingElseStaysOnMPV() {
    #expect(rule(source(range: .dolbyVision(profile: 7, compatibleWith: .hdr10))) == .mpv(.video))
    #expect(rule(source(range: .dolbyVision(profile: 8, compatibleWith: .sdr))) == .mpv(.video))
    #expect(rule(source(codec: "av1", range: .dolbyVision(profile: 10, compatibleWith: .hdr10))) == .mpv(.video))
    #expect(rule(source(range: .hdr10)) == .mpv(.video))
    #expect(rule(source(range: .hdr10Plus)) == .mpv(.video))
    #expect(rule(source(range: .hlg)) == .mpv(.video))
    #expect(rule(source(codec: "h264", range: .sdr)) == .mpv(.video))
}

@Test func displayThatCannotShowHDRUsesMPV() {
    #expect(rule(source(), hdrEligible: false) == .mpv(.display))
}

@Test func trueHDChoiceSwitchesToDolbyTrackInSameLanguage() {
    let audio = [
        AudioTrack(index: 1, language: "eng", codec: "truehd", isDefault: true),
        AudioTrack(index: 2, language: "fre", codec: "eac3"),
        AudioTrack(index: 3, language: "eng", codec: "ac3"),
    ]
    #expect(rule(source(audio: audio)) == .native(audioIndex: 3))
}

@Test func decodedAudioWithoutDolbyTrackInSameLanguageUsesMPV() {
    let audio = [
        AudioTrack(index: 1, language: "eng", codec: "dts", isDefault: true),
        AudioTrack(index: 2, language: "fre", codec: "eac3"),
    ]
    #expect(rule(source(audio: audio)) == .mpv(.audio))
    #expect(rule(source(audio: audio), audio: 2) == .native(audioIndex: 2))
    #expect(rule(source(audio: [AudioTrack(index: 1, codec: "opus")])) == .mpv(.audio))
}

@Test func bitmapAndASSSubtitlesForceMPVButTextDoesNot() {
    let subtitles = [
        SubtitleTrack(index: 2, language: "eng", codec: "PGSSUB"),
        SubtitleTrack(index: 3, language: "eng", codec: "ass"),
        SubtitleTrack(index: 4, language: "eng", codec: "subrip"),
    ]
    #expect(rule(source(subtitles: subtitles), subtitle: 2) == .mpv(.subtitle))
    #expect(rule(source(subtitles: subtitles), subtitle: 3) == .mpv(.subtitle))
    #expect(rule(source(subtitles: subtitles), subtitle: 4) == .native(audioIndex: 1))
    #expect(rule(source(subtitles: subtitles), subtitle: nil) == .native(audioIndex: 1))
}

@Test func everySourcePlaysInMPVUntilTheNativeEngineExists() {
    let native = source()
    #expect(rule(native) == .native(audioIndex: 1))
    #expect(EngineChooser.engine(for: native, audioIndex: nil, subtitleIndex: nil, hdrEligible: true) == .mpv)
}
