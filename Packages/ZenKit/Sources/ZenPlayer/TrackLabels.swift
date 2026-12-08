import Foundation
import ZenCore

/// How the info panel names tracks: a language as the name, then title, codec and channels.
extension AudioTrack {
    public var displayName: String { Language.displayName(language) ?? title ?? "Track \(index)" }

    public var displayDetail: String {
        let layout: String? = switch channels {
        case nil: nil
        case 1: "Mono"
        case 2: "Stereo"
        case 6: "5.1"
        case 8: "7.1"
        case let count?: "\(count) ch"
        }
        return [distinct(title, from: displayName), Codec.name(codec), layout].compactMap { $0 }.joined(separator: " · ")
    }
}

extension SubtitleTrack {
    public var displayName: String { Language.displayName(language) ?? title ?? "Track \(index)" }

    public var displayDetail: String {
        [distinct(title, from: displayName), Codec.name(codec), isForced ? "Forced" : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

private func distinct(_ title: String?, from name: String) -> String? {
    guard let title, !title.isEmpty, title.caseInsensitiveCompare(name) != .orderedSame else { return nil }
    return title
}

extension Language {
    /// `English` for `eng`, `en` or `en-GB`; nil for a missing or unknown code.
    static func displayName(_ code: String?) -> String? {
        guard let code = normalized(code), code != undetermined else { return nil }
        return Locale.current.localizedString(forLanguageCode: code)
    }
}

enum Codec {
    static func name(_ codec: String) -> String {
        names[codec.lowercased()] ?? codec.uppercased()
    }

    private static let names = [
        "aac": "AAC", "ac3": "Dolby Digital", "eac3": "Dolby Digital+", "truehd": "TrueHD", "mlp": "TrueHD",
        "dts": "DTS", "dca": "DTS", "flac": "FLAC", "alac": "ALAC", "opus": "Opus", "vorbis": "Vorbis", "mp3": "MP3",
        "pcm_s16le": "PCM", "pcm_s24le": "PCM",
        "subrip": "SRT", "srt": "SRT", "ass": "ASS", "ssa": "SSA", "webvtt": "WebVTT", "vtt": "WebVTT", "mov_text": "Text",
        "pgssub": "PGS", "pgs": "PGS", "hdmv_pgs_subtitle": "PGS", "dvdsub": "VobSub", "dvd_subtitle": "VobSub",
        "vobsub": "VobSub", "dvb_subtitle": "DVB",
    ]
}
