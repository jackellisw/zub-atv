import Foundation
import ZenCore

/// One line of the stats overlay.
public struct StatsRow: Hashable, Sendable {
    public var label: String
    public var value: String
}

extension PlayerStats {
    /// The stats overlay, one compact row per concern. A dash marks a value the engine has not reported yet.
    public var rows: [StatsRow] {
        let size = resolution.map { "\($0.width)×\($0.height)" }
        let rate = fps.map { String(format: "%.3f fps", $0) }
        let range = dynamicRange.map(Self.name)
        let color = colorSpace.map { "\($0.primaries) / \($0.transfer)" }
        return [
            StatsRow(label: "Engine", value: join([engine?.rawValue, engineNote])),
            StatsRow(label: "Video", value: join([size, videoCodec.map(Codec.videoName), rate])),
            StatsRow(label: "Range", value: join([range, color])),
            StatsRow(label: "Decoder", value: hardwareDecoder ?? "software"),
            StatsRow(label: "Dropped", value: "\(droppedFrames) output · \(decoderDroppedFrames) decoder"),
            StatsRow(label: "Bitrate", value: join([videoBitrate.map { "video \(Self.megabits($0))" }, audioBitrate.map { "audio \(Self.megabits($0))" }])),
            StatsRow(label: "Audio", value: join([audioCodec.map(Codec.name)])),
            StatsRow(label: "Network", value: join([networkSpeed.map { Self.megabits($0 * 8) }])),
            StatsRow(label: "Buffer", value: join([bufferSeconds.map { String(format: "%.1f s ahead", $0) }])),
            StatsRow(label: "Timing", value: join([startupTime.map { "start \(Self.ms($0))" }, lastSeekTime.map { "seek \(Self.ms($0))" }, seeks > 0 ? "seeks \(seeks)" : nil])),
        ]
    }

    private func join(_ parts: [String?]) -> String {
        let present = parts.compactMap { $0 }
        return present.isEmpty ? "–" : present.joined(separator: " · ")
    }

    static func megabits(_ bitsPerSecond: Int) -> String {
        String(format: "%.1f Mb/s", Double(bitsPerSecond) / 1_000_000)
    }

    private static func ms(_ duration: Duration) -> String {
        "\(Int((duration / .milliseconds(1)).rounded())) ms"
    }

    static func name(_ range: DynamicRange) -> String {
        switch range {
        case .sdr: "SDR"
        case .hdr10: "HDR10"
        case .hdr10Plus: "HDR10+"
        case .hlg: "HLG"
        case .dolbyVision(let profile, _): "Dolby Vision \(profile)"
        }
    }
}

extension Codec {
    static func videoName(_ codec: String) -> String {
        ["h264": "H.264", "hevc": "HEVC", "h265": "HEVC", "av1": "AV1", "vp9": "VP9", "mpeg2video": "MPEG-2", "vc1": "VC-1"][codec.lowercased()]
            ?? codec.uppercased()
    }
}
