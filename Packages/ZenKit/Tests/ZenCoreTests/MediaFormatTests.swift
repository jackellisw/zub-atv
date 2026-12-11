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

@Test func highlightsKeepTwoStandoutFormats() {
    let atmos = AudioFormat(codec: .trueHD(atmos: true), channels: 8)
    let surround = AudioFormat(codec: .eac3(atmos: false), channels: 6)
    #expect(MediaFormat(resolution: .uhd, range: .hdr10, videoCodec: "hevc", audio: surround).highlights == ["4K", "HDR10"])
    #expect(MediaFormat(resolution: .uhd, range: .dolbyVision(profile: 8, compatibleWith: .hdr10), videoCodec: "hevc", audio: atmos).highlights == ["4K", "Dolby Vision"])
    #expect(MediaFormat(resolution: .hd, range: .sdr, videoCodec: "h264", audio: atmos).highlights == ["Dolby Atmos"])
    #expect(MediaFormat(resolution: .hd, range: .sdr, videoCodec: "h264", audio: surround, versions: 2).highlights.isEmpty)
}

@Test func fileFactsReadAsInfuseWritesThem() {
    let file = MediaFile(
        name: "1000-lb Sisters - S09E01.mkv", size: 2_700_000_000, bitrate: 8_700_000, width: 1920, height: 1080,
        frameRate: 23.976025, audio: AudioFormat(codec: .eac3(atmos: false), channels: 2)
    )
    let format = MediaFormat(resolution: .hd, range: .sdr, videoCodec: "h264", audio: nil, file: file)
    #expect(format.fileFacts == ["2.7 GB", "H.264", "(1080p)", "E-AC3 2.0", "8.7 Mbps", "23.976 fps"])
}

@Test func fileFactsLeaveOutWhatTheServerDidNotSay() {
    let format = MediaFormat(resolution: .sd, range: .sdr, videoCodec: "", audio: nil, file: MediaFile(frameRate: 25))
    #expect(format.fileFacts == ["25 fps"])
}

@Test func linesGoByEitherSide() {
    #expect(MediaFile(width: 1920, height: 800).lines == 1080)
    #expect(MediaFile(width: 3840, height: 1600).lines == 2160)
    #expect(MediaFile(width: 1280, height: 534).lines == 720)
    #expect(MediaFile(width: 720, height: 576).lines == 576)
    #expect(MediaFile(width: 1920).lines == nil)
}

@Test func audioNamesGiveALosslessTracksBitDepth() {
    #expect(AudioFormat(codec: .flac, channels: 6).name(bitDepth: 24) == "FLAC 24-bit 5.1")
    #expect(AudioFormat(codec: .trueHD(atmos: true), channels: 8).name(bitDepth: 24) == "TrueHD Atmos 24-bit 7.1")
    #expect(AudioFormat(codec: .aac, channels: 2).name(bitDepth: 16) == "AAC 2.0")
    #expect(AudioFormat(codec: .other("mp3"), channels: nil).name(bitDepth: nil) == "MP3")
}

@Test func bitratesUnderAMegabitReadInKilobits() {
    func facts(_ bits: Int) -> [String] {
        MediaFormat(resolution: .sd, range: .sdr, videoCodec: "", audio: nil, file: MediaFile(bitrate: bits)).fileFacts
    }
    #expect(facts(850_000) == ["850 kbps"])
    #expect(facts(3_158_665) == ["3.2 Mbps"])
}
