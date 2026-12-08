import Foundation

public enum DynamicRange: Hashable, Codable, Sendable {
    case sdr
    case hdr10
    case hdr10Plus
    case hlg
    /// `profile` is the Dolby Vision profile (5, 7, 8). `compatibleWith` is the
    /// fallback layer a non-DV renderer shows (for profile 8.1 that is HDR10).
    case dolbyVision(profile: Int, compatibleWith: Fallback?)

    public enum Fallback: String, Hashable, Codable, Sendable { case hdr10, hlg, sdr }

    public var isHDR: Bool { self != .sdr }
}

public struct VideoTrack: Hashable, Codable, Sendable {
    public var codec: String
    public var width: Int
    public var height: Int
    public var frameRate: Double?
    public var bitDepth: Int?
    public var range: DynamicRange
    public var bitrate: Int?

    public init(codec: String, width: Int, height: Int, frameRate: Double? = nil, bitDepth: Int? = nil, range: DynamicRange = .sdr, bitrate: Int? = nil) {
        self.codec = codec; self.width = width; self.height = height; self.frameRate = frameRate
        self.bitDepth = bitDepth; self.range = range; self.bitrate = bitrate
    }
}

/// `index` is the stream index in the source file; it is what the player selects by.
public struct AudioTrack: Hashable, Codable, Sendable, Identifiable {
    public var index: Int
    public var language: String?
    public var title: String?
    public var codec: String
    public var channels: Int?
    public var isDefault: Bool
    public var id: Int { index }

    public init(index: Int, language: String? = nil, title: String? = nil, codec: String, channels: Int? = nil, isDefault: Bool = false) {
        self.index = index; self.language = language; self.title = title; self.codec = codec
        self.channels = channels; self.isDefault = isDefault
    }
}

public struct SubtitleTrack: Hashable, Codable, Sendable, Identifiable {
    public var index: Int
    public var language: String?
    public var title: String?
    public var codec: String
    public var isDefault: Bool
    public var isForced: Bool
    /// Set for subtitles that live outside the media file (server sidecar files).
    public var externalURL: URL?
    public var id: Int { index }

    public init(index: Int, language: String? = nil, title: String? = nil, codec: String, isDefault: Bool = false, isForced: Bool = false, externalURL: URL? = nil) {
        self.index = index; self.language = language; self.title = title; self.codec = codec
        self.isDefault = isDefault; self.isForced = isForced; self.externalURL = externalURL
    }

    public var isBitmap: Bool { ["pgssub", "pgs", "hdmv_pgs_subtitle", "dvdsub", "dvd_subtitle", "vobsub"].contains(codec.lowercased()) }
}

public struct Chapter: Hashable, Codable, Sendable {
    public var start: TimeInterval
    public var name: String?
    public init(start: TimeInterval, name: String?) { self.start = start; self.name = name }
}

public struct MediaSegment: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case intro, outro, recap, preview, commercial }
    public var kind: Kind
    public var start: TimeInterval
    public var end: TimeInterval
    public init(kind: Kind, start: TimeInterval, end: TimeInterval) { self.kind = kind; self.start = start; self.end = end }

    public func contains(_ t: TimeInterval) -> Bool { t >= start && t < end }
}

/// Scrubbing thumbnails packed into tile sheets (Jellyfin trickplay).
public struct TrickplayManifest: Hashable, Codable, Sendable {
    public var thumbnailWidth: Int
    public var thumbnailHeight: Int
    public var columns: Int
    public var rows: Int
    public var count: Int
    /// Seconds between thumbnails.
    public var interval: TimeInterval
    /// URL of tile sheet `n` (0-based).
    public var sheetURLTemplate: String

    public init(thumbnailWidth: Int, thumbnailHeight: Int, columns: Int, rows: Int, count: Int, interval: TimeInterval, sheetURLTemplate: String) {
        self.thumbnailWidth = thumbnailWidth; self.thumbnailHeight = thumbnailHeight; self.columns = columns
        self.rows = rows; self.count = count; self.interval = interval; self.sheetURLTemplate = sheetURLTemplate
    }

    /// Which sheet holds the thumbnail for time `t`, and the thumbnail's cell in it.
    public func locate(_ t: TimeInterval) -> (sheet: Int, column: Int, row: Int) {
        let n = max(0, min(count - 1, Int(t / interval)))
        let perSheet = columns * rows
        let inSheet = n % perSheet
        return (n / perSheet, inSheet % columns, inSheet / columns)
    }

    public func sheetURL(_ sheet: Int) -> URL? {
        URL(string: sheetURLTemplate.replacingOccurrences(of: "{sheet}", with: String(sheet)))
    }
}

/// Where a stream came from decides where progress is reported.
public enum PlaybackOrigin: Hashable, Codable, Sendable {
    case server(item: ItemID, mediaSourceID: String, playSessionID: String?)
    /// Progress for addon streams lives on the Apple TV only.
    case addon(addonID: String, contentID: String)
}

/// The same media in a form Apple's player opens, with nothing re-encoded. AVPlayer reads
/// MP4, MOV and HLS but not Matroska, so other containers go through a server remux that
/// copies the video and audio streams into HLS fMP4.
public struct NativeSource: Hashable, Codable, Sendable {
    public enum Delivery: String, Hashable, Codable, Sendable {
        /// The file itself: it is already MP4 or MOV.
        case file
        /// The server's HLS fMP4 remux of the file.
        case remux
    }

    public struct Variant: Hashable, Codable, Sendable {
        /// The `AudioTrack.index` it plays; nil for a source without audio.
        public var audioIndex: Int?
        public var url: URL
        public init(audioIndex: Int?, url: URL) { self.audioIndex = audioIndex; self.url = url }
    }

    public var delivery: Delivery
    /// One per audio track Apple's player takes as it is. A track left out would need
    /// re-encoding, so only mpv plays it. A file lists its own URL for each track.
    public var variants: [Variant]
    /// `AudioTrack.index` of each audio option Apple's player lists, in its order. Empty for a
    /// remux, which carries one audio track per variant.
    public var audioOptions: [Int]
    /// `SubtitleTrack.index` of each subtitle option Apple's player lists, in its order.
    public var subtitleOptions: [Int]

    public init(delivery: Delivery, variants: [Variant], audioOptions: [Int] = [], subtitleOptions: [Int] = []) {
        self.delivery = delivery; self.variants = variants; self.audioOptions = audioOptions; self.subtitleOptions = subtitleOptions
    }

    /// The variant that plays `audio`; for nil, the only variant of a source without audio.
    public func variant(audio: Int?) -> Variant? {
        variants.first { $0.audioIndex == audio }
    }
}

/// Everything a player engine needs to start, independent of where it came from.
public struct PlaybackSource: Hashable, Codable, Sendable {
    /// The file itself, which mpv plays.
    public var url: URL
    public var headers: [String: String]
    public var origin: PlaybackOrigin
    public var title: String
    /// The show an episode belongs to, so choices such as subtitles can be remembered per show.
    /// Nil for movies.
    public var seriesID: ItemID?
    public var container: String?
    public var runtime: TimeInterval?
    public var video: VideoTrack?
    public var audio: [AudioTrack]
    public var subtitles: [SubtitleTrack]
    public var chapters: [Chapter]
    public var segments: [MediaSegment]
    public var trickplay: TrickplayManifest?
    public var startPosition: TimeInterval
    public var fileSize: Int64?
    /// Nil when Apple's player cannot take the file without re-encoding it.
    public var native: NativeSource?

    public init(
        url: URL, headers: [String: String] = [:], origin: PlaybackOrigin, title: String, seriesID: ItemID? = nil, container: String? = nil,
        runtime: TimeInterval? = nil, video: VideoTrack? = nil, audio: [AudioTrack] = [], subtitles: [SubtitleTrack] = [],
        chapters: [Chapter] = [], segments: [MediaSegment] = [], trickplay: TrickplayManifest? = nil,
        startPosition: TimeInterval = 0, fileSize: Int64? = nil, native: NativeSource? = nil
    ) {
        self.url = url; self.headers = headers; self.origin = origin; self.title = title; self.seriesID = seriesID
        self.container = container
        self.runtime = runtime; self.video = video; self.audio = audio; self.subtitles = subtitles; self.chapters = chapters
        self.segments = segments; self.trickplay = trickplay; self.startPosition = startPosition; self.fileSize = fileSize
        self.native = native
    }
}

/// Progress events the player emits; the origin decides who records them.
public enum PlaybackEvent: Hashable, Sendable {
    case started(position: TimeInterval)
    case progress(position: TimeInterval, paused: Bool)
    case stopped(position: TimeInterval)
}
