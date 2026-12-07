import ZenCore

/// The engines the app can play through. The native Dolby Vision engine is build step 2;
/// adding it means a `native` case here and mapping `EngineRule.native` to it below.
public enum EngineKind: Hashable, Sendable {
    case mpv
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
        /// The audio needs decoding on the device and has no Dolby track in the same language.
        case audio
        /// An ASS, PGS or other subtitle the server would burn in.
        case subtitle
    }
}

public enum EngineChooser {
    public static func engine(
        for source: PlaybackSource, audioIndex: Int?, subtitleIndex: Int?, hdrEligible: Bool
    ) -> EngineKind {
        switch rule(for: source, audioIndex: audioIndex, subtitleIndex: subtitleIndex, hdrEligible: hdrEligible) {
        case .native, .mpv: .mpv
        }
    }

    /// `audioIndex` and `subtitleIndex` are the user's choices (nil subtitle means off).
    /// A nil audio index means the source's default track.
    public static func rule(
        for source: PlaybackSource, audioIndex: Int?, subtitleIndex: Int?, hdrEligible: Bool
    ) -> EngineRule {
        guard let video = source.video, nativeDolbyVision(video) else { return .mpv(.video) }
        guard hdrEligible else { return .mpv(.display) }

        let audio = audioIndex.flatMap { i in source.audio.first { $0.index == i } }
            ?? source.audio.first(where: \.isDefault) ?? source.audio.first
        var copiedIndex: Int?
        if let audio {
            guard let copied = copiedAudio(for: audio, in: source) else { return .mpv(.audio) }
            copiedIndex = copied.index
        }

        if let subtitleIndex, let subtitle = source.subtitles.first(where: { $0.index == subtitleIndex }),
           !serverTextFormats.contains(subtitle.codec.lowercased()) {
            return .mpv(.subtitle)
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

    /// Text formats the server converts to WebVTT without burning them in.
    private static let serverTextFormats: Set<String> = ["srt", "subrip", "vtt", "webvtt", "mov_text", "ttml", "text"]

    /// The track the server copies for `audio`: itself when AVPlayer decodes it, else a Dolby
    /// track in the same language when `audio` is TrueHD or DTS.
    private static func copiedAudio(for audio: AudioTrack, in source: PlaybackSource) -> AudioTrack? {
        let codec = audio.codec.lowercased()
        if copyableAudio.contains(codec) { return audio }
        guard decodedAudio.contains(codec) else { return nil }
        return source.audio.first { dolbyAudio.contains($0.codec.lowercased()) && $0.language == audio.language }
    }

    private static let copyableAudio: Set<String> = ["aac", "ac3", "eac3", "flac", "alac"]
    private static let dolbyAudio: Set<String> = ["ac3", "eac3"]
    private static let decodedAudio: Set<String> = ["truehd", "mlp", "dts", "dca"]
}
