import ZenCore

/// The engines the app plays through.
public enum EngineKind: String, Hashable, Sendable {
    /// libmpv: plays every file, and shows Dolby Vision as HDR10.
    case mpv
    /// AVPlayer on the file or the server's copy remux: true Dolby Vision for profiles 5 and 8.
    case native
}

/// What the rule in docs/research/player.md ("Rule: native engine or mpv") decides for a source.
public enum EngineRule: Hashable, Sendable {
    /// Apple's path can show this Dolby Vision. `audioIndex` is the track the server copies,
    /// which may be a Dolby substitute for a TrueHD or DTS choice.
    case native(audioIndex: Int?)
    case mpv(Reason)

    public enum Reason: Hashable, Sendable {
        /// Not HEVC Dolby Vision profile 5, 8.1 or 8.4.
        case video
        /// `AVPlayer.eligibleForHDRPlayback` is false.
        case display
        /// The server offers no form of the file Apple's player opens without re-encoding.
        case unavailable
        /// The audio needs decoding on the device and has no Dolby track in the same language.
        case audio
        /// An ASS, PGS or other subtitle the native path cannot show.
        case subtitle
    }
}

public enum EngineChooser {
    public static func engine(
        for source: PlaybackSource, audioIndex: Int?, subtitleIndex: Int?, hdrEligible: Bool
    ) -> EngineKind {
        switch rule(for: source, audioIndex: audioIndex, subtitleIndex: subtitleIndex, hdrEligible: hdrEligible) {
        case .native: .native
        case .mpv: .mpv
        }
    }

    /// `audioIndex` and `subtitleIndex` are the user's choices (nil subtitle means off).
    /// A nil audio index means the source's default track.
    public static func rule(
        for source: PlaybackSource, audioIndex: Int?, subtitleIndex: Int?, hdrEligible: Bool
    ) -> EngineRule {
        guard let video = source.video, nativeDolbyVision(video) else { return .mpv(.video) }
        guard hdrEligible else { return .mpv(.display) }
        return tracks(for: source, audioIndex: audioIndex, subtitleIndex: subtitleIndex)
    }

    /// The rule's track half, whatever the video: whether the native engine can play these
    /// choices, and the audio it copies. Also asked when a choice changes during playback.
    public static func tracks(for source: PlaybackSource, audioIndex: Int?, subtitleIndex: Int?) -> EngineRule {
        guard let native = source.native else { return .mpv(.unavailable) }
        let audio = audioIndex.flatMap { i in source.audio.first { $0.index == i } }
            ?? source.audio.first(where: \.isDefault) ?? source.audio.first
        var copiedIndex: Int?
        if let audio {
            guard let copied = copiedAudio(for: audio, in: source, native) else { return .mpv(.audio) }
            copiedIndex = copied.index
        }
        if let subtitleIndex {
            guard let subtitle = source.subtitles.first(where: { $0.index == subtitleIndex }),
                  shownFormats.contains(subtitle.codec.lowercased()), native.subtitleOptions.contains(subtitleIndex)
            else { return .mpv(.subtitle) }
        }
        return .native(audioIndex: copiedIndex)
    }

    private static func nativeDolbyVision(_ video: VideoTrack) -> Bool {
        guard ["hevc", "h265"].contains(video.codec.lowercased()) else { return false }
        switch video.range {
        case .dolbyVision(5, _), .dolbyVision(8, .hdr10?), .dolbyVision(8, .hlg?): return true
        default: return false
        }
    }

    /// Text formats the native path shows as WebVTT without losing anything. ASS loses its styling.
    private static let shownFormats: Set<String> = ["srt", "subrip", "vtt", "webvtt", "mov_text", "ttml", "text"]

    /// The track the server copies for `audio`: itself when Apple's player takes it, else a Dolby
    /// track in the same language when `audio` is TrueHD or DTS.
    private static func copiedAudio(for audio: AudioTrack, in source: PlaybackSource, _ native: NativeSource) -> AudioTrack? {
        if native.variant(audio: audio.index) != nil { return audio }
        guard decodedAudio.contains(audio.codec.lowercased()) else { return nil }
        return source.audio.first {
            dolbyAudio.contains($0.codec.lowercased()) && $0.language == audio.language && native.variant(audio: $0.index) != nil
        }
    }

    private static let dolbyAudio: Set<String> = ["ac3", "eac3"]
    private static let decodedAudio: Set<String> = ["truehd", "mlp", "dts", "dca"]
}

extension EngineRule.Reason {
    /// Why mpv plays, for the stats overlay.
    var summary: String {
        switch self {
        case .video: "not Dolby Vision 5 or 8"
        case .display: "display not HDR eligible"
        case .unavailable: "no stream-copy form for AVPlayer"
        case .audio: "audio needs decoding"
        case .subtitle: "subtitle needs mpv"
        }
    }
}
