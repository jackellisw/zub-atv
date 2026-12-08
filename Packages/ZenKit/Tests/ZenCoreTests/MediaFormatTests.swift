import Testing
import ZenCore

@Test func resolutionGoesByEitherSide() {
    #expect(MediaFormat.Resolution(width: 3840, height: 1600) == .uhd)
    #expect(MediaFormat.Resolution(width: 1920, height: 800) == .hd)
    #expect(MediaFormat.Resolution(width: 1280, height: 720) == .hd)
    #expect(MediaFormat.Resolution(width: 720, height: 576) == .sd)
}

@Test func audioBadges() {
    func badge(_ codec: AudioFormat.Codec, _ channels: Int?) -> String { AudioFormat(codec: codec, channels: channels).badge }
    #expect(badge(.trueHD(atmos: true), 8) == "Dolby Atmos")
    #expect(badge(.eac3(atmos: true), 6) == "Dolby Atmos")
    #expect(badge(.dtsX, 8) == "DTS:X")
    #expect(badge(.trueHD(atmos: false), 8) == "TrueHD 7.1")
    #expect(badge(.dtsHDMA, 6) == "DTS-HD MA 5.1")
    #expect(badge(.eac3(atmos: false), 6) == "5.1")
    #expect(badge(.aac, 2) == "2.0")
    #expect(badge(.aac, 1) == "Mono")
}

@Test func bestAudioPrefersImmersiveThenLosslessThenChannels() {
    let stereo = AudioFormat(codec: .aac, channels: 2)
    let surround = AudioFormat(codec: .ac3, channels: 6)
    let lossless = AudioFormat(codec: .dtsHDMA, channels: 6)
    let atmos = AudioFormat(codec: .eac3(atmos: true), channels: 6)
    #expect(AudioFormat.best([stereo, surround]) == surround)
    #expect(AudioFormat.best([surround, lossless, stereo]) == lossless)
    #expect(AudioFormat.best([lossless, atmos]) == atmos)
    #expect(AudioFormat.best([]) == nil)
}

@Test func silentSDRFileShowsOnlyItsResolution() {
    let format = MediaFormat(resolution: .sd, range: .sdr, videoCodec: "mpeg2video", audio: nil)
    #expect(format.badges == ["SD"])
}
