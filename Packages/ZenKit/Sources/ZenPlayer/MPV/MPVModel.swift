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
            ("target-colorspace-hint", "yes"),
            ("ao", "avfoundation"), ("audio-channels", "auto-safe"), ("audio-format", "float"),
            ("cache", "yes"),
            // Reads ahead until the byte cap: about 10 s of a 100 Mb/s remux, 2.5 s behind.
            ("demuxer-max-bytes", "128MiB"), ("demuxer-max-back-bytes", "32MiB"),
            ("demuxer-seekable-cache", "yes"),
            ("hr-seek", "no"),
            ("demuxer-mkv-subtitle-preroll", "yes"), ("demuxer-mkv-subtitle-preroll-secs", "2"),
            ("network-timeout", "15"),
            ("video-sync", "display-resample"),
            ("keep-open", "yes"),
            ("idle", "yes"),
            ("input-default-bindings", "no"), ("input-vo-keyboard", "no"),
        ]
    }
}

/// What mpv has reported about the current file. `state` is the one value the app sees.
struct MPVPlayback: Hashable {
    enum Phase: Hashable {
        case idle
        /// `loadfile` is sent; mpv has not opened the file yet.
        case opening
        /// mpv opened the file and picked its tracks; no frame yet.
        case opened
        case loaded
        case failed(PlayerError)
    }

    var phase = Phase.idle
    var paused = false
    var pausedForCache = false
    var seeking = false
    var eofReached = false

    var state: PlayerState {
        switch phase {
        case .idle: .idle
        case .opening, .opened: .loading
        case .failed(let error): .failed(error)
        case .loaded:
            if eofReached { .ended }
            else if paused { .paused }
            else if pausedForCache || seeking { .buffering }
            else { .playing }
        }
    }

    /// Track choices sent before this would be overwritten when mpv opens the file.
    var fileIsOpen: Bool { phase == .opened || phase == .loaded }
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
