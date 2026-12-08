import Foundation
import ZenCore

/// What to show for subtitles.
public enum SubtitleMode: Hashable, Codable, Sendable {
    case off
    /// Forced subtitles only (signs and foreign dialogue), in the audio's language.
    case forcedOnly
    /// Full subtitles in a language (an ISO 639-1 code where one exists).
    case language(String)
}

/// The stream indexes a source should start with.
public struct TrackSelection: Hashable, Sendable {
    /// Why a track was picked, for the log.
    public enum Basis: String, Hashable, Sendable {
        /// A choice remembered for this show.
        case series
        /// A choice remembered from any title.
        case global
        /// The file's own default flags.
        case source
    }

    public var audio: Int?
    /// Nil means subtitles off.
    public var subtitle: Int?
    public var audioBasis: Basis
    public var subtitleBasis: Basis
}

/// Remembered audio and subtitle choices: per show, plus a global subtitle default.
///
/// Audio is remembered per show only. A learned global audio language would make a film's
/// Japanese dub play after one anime episode in Japanese, and the server's default flag already
/// follows the account's language setting.
///
/// The global subtitle default is kept per audio language, so English subtitles chosen for a
/// French film do not switch subtitles on for the next English one.
public struct TrackPreferences: Hashable, Codable, Sendable {
    struct Choice: Hashable, Codable, Sendable {
        var audio: String?
        var subtitles: SubtitleMode?

        private enum CodingKeys: String, CodingKey { case audio = "a", subtitles = "s" }
    }

    /// Keyed by `ItemID.rawValue` of the show.
    var series: [String: Choice] = [:]
    /// Keyed by the audio language that was playing when the subtitle choice was made.
    var subtitlesByAudio: [String: SubtitleMode] = [:]

    public init() {}

    /// Remembers the audio track the user picked while `source` played, for its show.
    public mutating func remember(audio track: AudioTrack, in source: PlaybackSource) {
        guard let show = source.seriesID?.rawValue, let language = Language.normalized(track.language) else { return }
        series[show, default: Choice()].audio = language
    }

    /// Remembers the subtitle track (nil for off) the user picked while `audio` played.
    public mutating func remember(subtitle track: SubtitleTrack?, audio: AudioTrack?, in source: PlaybackSource) {
        let mode: SubtitleMode = switch track {
        case nil: .off
        case let track? where track.isForced: .forcedOnly
        case let track?: .language(Language.normalized(track.language) ?? Language.undetermined)
        }
        subtitlesByAudio[Language.normalized(audio?.language) ?? Language.undetermined] = mode
        if let show = source.seriesID?.rawValue { series[show, default: Choice()].subtitles = mode }
    }

    /// The tracks to start `source` with. Nil when the source lists no tracks, so the
    /// engine keeps its own choice.
    public func pick(for source: PlaybackSource) -> TrackSelection? {
        guard !source.audio.isEmpty || !source.subtitles.isEmpty else { return nil }
        let show = source.seriesID.flatMap { series[$0.rawValue] }

        var audioBasis = TrackSelection.Basis.source
        var audio = source.audio.first(where: \.isDefault) ?? source.audio.first
        if let language = show?.audio, let match = Self.best(source.audio.filter { Language.normalized($0.language) == language }) {
            audio = match
            audioBasis = .series
        }

        let audioLanguage = Language.normalized(audio?.language)
        let remembered: (SubtitleMode, TrackSelection.Basis)? =
            if let mode = show?.subtitles { (mode, .series) }
            else if let mode = subtitlesByAudio[audioLanguage ?? Language.undetermined] { (mode, .global) }
            else { nil }

        var subtitle = Self.sourceDefaultSubtitle(source.subtitles, audioLanguage: audioLanguage)
        var subtitleBasis = TrackSelection.Basis.source
        if case let (mode, basis)? = remembered, let picked = Self.subtitle(for: mode, in: source.subtitles, audioLanguage: audioLanguage) {
            subtitle = picked
            subtitleBasis = basis
        }
        return TrackSelection(audio: audio?.index, subtitle: subtitle?.index, audioBasis: audioBasis, subtitleBasis: subtitleBasis)
    }

    /// The track `mode` asks for. `.some(nil)` means off; nil means the mode has no match here
    /// (no subtitles in that language), so the source's default applies.
    private static func subtitle(for mode: SubtitleMode, in tracks: [SubtitleTrack], audioLanguage: String?) -> SubtitleTrack?? {
        switch mode {
        case .off:
            return .some(nil)
        case .forcedOnly:
            return .some(forced(tracks, audioLanguage: audioLanguage))
        case .language(let language):
            let matching = tracks.filter { (Language.normalized($0.language) ?? Language.undetermined) == language }
            guard let track = best(matching.filter { !$0.isForced }) ?? matching.first else { return nil }
            return .some(track)
        }
    }

    /// The file's default subtitle, else a forced one in the audio's language, else off.
    private static func sourceDefaultSubtitle(_ tracks: [SubtitleTrack], audioLanguage: String?) -> SubtitleTrack? {
        tracks.first(where: \.isDefault) ?? forced(tracks, audioLanguage: audioLanguage)
    }

    private static func forced(_ tracks: [SubtitleTrack], audioLanguage: String?) -> SubtitleTrack? {
        let forced = tracks.filter(\.isForced)
        return forced.first { Language.normalized($0.language) == audioLanguage } ?? forced.first { $0.language == nil }
    }

    private static func best(_ tracks: [AudioTrack]) -> AudioTrack? { tracks.first(where: \.isDefault) ?? tracks.first }
    private static func best(_ tracks: [SubtitleTrack]) -> SubtitleTrack? { tracks.first(where: \.isDefault) ?? tracks.first }

    private enum CodingKeys: String, CodingKey { case series = "s", subtitlesByAudio = "g" }
}

/// Keeps `TrackPreferences` in UserDefaults, which tvOS never clears.
@MainActor
public final class TrackPreferencesStore {
    public private(set) var preferences: TrackPreferences
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "trackPreferences") {
        self.defaults = defaults
        self.key = key
        preferences = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(TrackPreferences.self, from: $0) } ?? TrackPreferences()
    }

    public func update(_ change: (inout TrackPreferences) -> Void) {
        change(&preferences)
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: key) }
    }
}

/// Language codes as servers and files write them (`eng`, `fre`, `en`, `pt-BR`), compared as one.
enum Language {
    static let undetermined = "und"

    /// ISO 639-1 where the language has one (`eng`, `en` and `en-US` all become `en`), else the lowercased code.
    static func normalized(_ code: String?) -> String? {
        guard let code = code?.lowercased(), !code.isEmpty else { return nil }
        let terminology = bibliographic[code] ?? code
        return Locale.LanguageCode(terminology).identifier(.alpha2) ?? terminology
    }

    /// ISO 639-2/B codes, which Foundation does not map.
    private static let bibliographic = [
        "alb": "sqi", "arm": "hye", "baq": "eus", "bur": "mya", "chi": "zho", "cze": "ces", "dut": "nld",
        "fre": "fra", "geo": "kat", "ger": "deu", "gre": "ell", "ice": "isl", "mac": "mkd", "mao": "mri",
        "may": "msa", "per": "fas", "rum": "ron", "slo": "slk", "tib": "bod", "wel": "cym",
    ]
}
