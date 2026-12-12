import Foundation
import ZenCore

/// Options set before `mpv_initialize`. docs/research/player.md section 1 gives the reason for each.
enum MPVOptions {
    static func startup(shaderCache: URL) -> [(String, String)] {
        [
            ("vo", "gpu-next"), ("gpu-api", "vulkan"), ("gpu-context", "moltenvk"),
            // libplacebo compiles its shaders on first use. Keep them across launches so
            // only the first play after install pays for it.
            ("gpu-shader-cache-dir", shaderCache.path),
            ("hwdec", "videotoolbox"),
            // Hardware-decode every codec VideoToolbox supports (HEVC, H.264, VP9, AV1, etc.).
            ("hwdec-codecs", "all"),
            ("target-colorspace-hint", "yes"),
            // Skip per-frame 4K HDR peak compute shader pass and use fast GPU scalers over MoltenVK
            // so high-bitrate 4K remuxes maintain locked frame pacing with zero dropped frames.
            ("hdr-compute-peak", "no"),
            ("scale", "bilinear"), ("cscale", "bilinear"), ("dscale", "bilinear"),
            ("ao", "avfoundation"), ("audio-channels", "auto-safe"), ("audio-format", "float"),
            ("cache", "yes"),
            // Start playback immediately without waiting to pre-fill the cache.
            ("cache-pause-initial", "no"),
            // ~20 s forward and ~10+ s backward on a 100 Mb/s 4K remux so both -10 s rewind
            // and +10 s skip hit RAM cache instantaneously without an HTTP Range round-trip.
            ("demuxer-max-bytes", "256MiB"), ("demuxer-max-back-bytes", "128MiB"),
            ("demuxer-readahead-secs", "60"), ("cache-secs", "60"),
            ("demuxer-seekable-cache", "yes"),
            ("hr-seek", "no"),
            ("demuxer-mkv-subtitle-preroll", "yes"), ("demuxer-mkv-subtitle-preroll-secs", "1"),
            ("vd-lavc-threads", "0"),
            ("network-timeout", "15"),
            // Resilient HTTP reconnection for WAN / debrid addon streams.
            ("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_delay_max=2"),
            // DisplayMatcher already hardware-matches TV refresh rate, so avoid continuous
            // multi-channel software audio resampling overhead.
            ("video-sync", "audio"),
            ("keep-open", "yes"),
            ("idle", "yes"),
            ("input-default-bindings", "no"), ("input-vo-keyboard", "no"),
        ]
    }
}

/// mpv's `track-list`, mapped to the stream indexes the app selects by.
struct MPVTrackList {
    enum Kind: String { case audio, sub }

    struct Track: Decodable, Hashable {
        var id: Int
        var type: String
        var ffIndex: Int?
        var external: Bool
        var externalFilename: String?
        var selected: Bool

        enum CodingKeys: String, CodingKey {
            case id, type, external, selected
            case ffIndex = "ff-index"
            case externalFilename = "external-filename"
        }
    }

    private let tracks: [Track]
    private let sidecars: [SubtitleTrack]

    /// `json` is the `track-list` property as a string. `sidecars` are the source's external
    /// subtitles, which mpv lists by URL instead of by stream index.
    init(json: String, sidecars: [SubtitleTrack]) throws {
        tracks = try JSONDecoder().decode([Track].self, from: Data(json.utf8))
        self.sidecars = sidecars
    }

    func selectedIndex(_ kind: Kind) -> Int? {
        tracks.first { $0.type == kind.rawValue && $0.selected }.flatMap(streamIndex)
    }

    func mpvID(forStream index: Int, _ kind: Kind) -> Int? {
        tracks.first { $0.type == kind.rawValue && streamIndex($0) == index }?.id
    }

    private func streamIndex(_ track: Track) -> Int? {
        guard track.external else { return track.ffIndex }
        return sidecars.first { $0.externalURL?.absoluteString == track.externalFilename }?.index
    }
}

/// mpv property values read as strings, parsed into the app's types.
struct MPVProperties: Sendable {
    static let videoNames = [
        "video-params/w", "video-params/h", "video-params/primaries", "video-params/gamma",
        "current-tracks/video/codec", "current-tracks/video/dolby-vision-profile",
        "container-fps", "estimated-vf-fps",
    ]

    static let statsNames = [
        "video-params/w", "video-params/h", "video-params/primaries", "video-params/gamma",
        "current-tracks/video/codec", "current-tracks/video/dolby-vision-profile", "current-tracks/audio/codec",
        "hwdec-current", "container-fps", "estimated-vf-fps", "frame-drop-count", "decoder-frame-drop-count",
        "video-bitrate", "audio-bitrate", "cache-speed", "demuxer-cache-duration", "demuxer-cache-state",
    ]

    var values: [String: String]

    func string(_ name: String) -> String? { values[name].flatMap { $0.isEmpty ? nil : $0 } }
    func double(_ name: String) -> Double? { string(name).flatMap(Double.init) }
    func int(_ name: String) -> Int? { double(name).map { Int($0) } }

    var dynamicRange: DynamicRange? {
        if let profile = int("current-tracks/video/dolby-vision-profile"), profile > 0 {
            return .dolbyVision(profile: profile, compatibleWith: nil)
        }
        return switch string("video-params/gamma") {
        case nil: nil
        case "pq": .hdr10
        case "hlg": .hlg
        default: .sdr
        }
    }

    var videoTrack: VideoTrack? {
        guard let codec = string("current-tracks/video/codec"), let w = int("video-params/w"), let h = int("video-params/h")
        else { return nil }
        return VideoTrack(
            codec: codec, width: w, height: h,
            frameRate: double("container-fps") ?? double("estimated-vf-fps"), range: dynamicRange ?? .sdr
        )
    }

    var stats: PlayerStats {
        var s = PlayerStats()
        if let w = int("video-params/w"), let h = int("video-params/h") { s.resolution = .init(width: w, height: h) }
        s.videoCodec = string("current-tracks/video/codec")
        s.audioCodec = string("current-tracks/audio/codec")
        s.hardwareDecoder = string("hwdec-current").flatMap { $0 == "no" ? nil : $0 }
        s.fps = double("container-fps") ?? double("estimated-vf-fps")
        s.droppedFrames = int("frame-drop-count") ?? 0
        s.decoderDroppedFrames = int("decoder-frame-drop-count") ?? 0
        s.videoBitrate = int("video-bitrate")
        s.audioBitrate = int("audio-bitrate")
        s.networkSpeed = int("cache-speed")
        s.bufferSeconds = double("demuxer-cache-duration")
        if let p = string("video-params/primaries"), let t = string("video-params/gamma") {
            s.colorSpace = .init(primaries: p, transfer: t)
        }
        s.dynamicRange = dynamicRange
        return s
    }

    /// The cached span that holds `time`, from `demuxer-cache-state`.
    func bufferedRange(at time: TimeInterval) -> ClosedRange<TimeInterval>? {
        struct CacheState: Decodable {
            struct Span: Decodable { var start: Double; var end: Double }
            var seekableRanges: [Span]
            enum CodingKeys: String, CodingKey { case seekableRanges = "seekable-ranges" }
        }
        guard let json = string("demuxer-cache-state"),
              let state = try? JSONDecoder().decode(CacheState.self, from: Data(json.utf8)),
              let span = state.seekableRanges.first(where: { $0.start <= time && time <= $0.end })
        else { return nil }
        return span.start...span.end
    }
}
