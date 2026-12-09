import Foundation
import ZenCore

/// A snapshot for the stats overlay, refreshed about once a second.
public struct PlayerStats: Hashable, Sendable {
    public struct Resolution: Hashable, Sendable {
        public var width: Int
        public var height: Int
    }

    /// Colour primaries and transfer function, in mpv's names (`bt.2020`, `pq`).
    public struct ColorSpace: Hashable, Sendable {
        public var primaries: String
        public var transfer: String
    }

    /// The engine playing, and how it reads the file or why mpv plays it.
    public var engine: EngineKind?
    public var engineNote: String?
    public var resolution: Resolution?
    public var videoCodec: String?
    public var audioCodec: String?
    /// The hardware decoder in use, such as `videotoolbox`. Nil means software decoding.
    public var hardwareDecoder: String?
    public var fps: Double?
    /// Frames the video output dropped.
    public var droppedFrames = 0
    /// Frames the decoder dropped because video fell behind audio.
    public var decoderDroppedFrames = 0
    /// Bits per second.
    public var videoBitrate: Int?
    public var audioBitrate: Int?
    /// Bytes per second read from the network over the last second.
    public var networkSpeed: Int?
    /// Seconds of media cached ahead of the play position.
    public var bufferSeconds: Double?
    public var colorSpace: ColorSpace?
    public var dynamicRange: DynamicRange?
    /// From `load` to the first frame.
    public var startupTime: Duration?
    /// From the last seek request to playback restarting at the target.
    public var lastSeekTime: Duration?
    /// Seeks asked of the engine since `load`.
    public var seeks = 0

    public init() {}
}

extension PlayerStats: CustomStringConvertible {
    /// One line, for logs and the debug overlay.
    public var description: String {
        func ms(_ d: Duration?) -> String { d.map { "\(Int(($0 / .milliseconds(1)).rounded()))ms" } ?? "-" }
        func rate(_ bits: Int?) -> String { bits.map { String(format: "%.2fMb/s", Double($0) / 1_000_000) } ?? "-" }
        let size = resolution.map { "\($0.width)x\($0.height)" } ?? "-"
        let color = colorSpace.map { "\($0.primaries)/\($0.transfer)" } ?? "-"
        let range = dynamicRange.map { String(describing: $0) } ?? "-"
        return [
            "engine=\(engine?.rawValue ?? "-")", size, videoCodec ?? "-", "hwdec=\(hardwareDecoder ?? "no")",
            "fps=\(fps.map { String(format: "%.3f", $0) } ?? "-")",
            "drop=\(droppedFrames)/\(decoderDroppedFrames)",
            "vbr=\(rate(videoBitrate))", "audio=\(audioCodec ?? "-")", "abr=\(rate(audioBitrate))",
            "net=\(networkSpeed.map { String(format: "%.1fMB/s", Double($0) / 1_000_000) } ?? "-")",
            "buffer=\(bufferSeconds.map { String(format: "%.1fs", $0) } ?? "-")",
            "color=\(color)", "range=\(range)",
            "startup=\(ms(startupTime))", "seek=\(ms(lastSeekTime))", "seeks=\(seeks)",
        ].joined(separator: " ")
    }
}
