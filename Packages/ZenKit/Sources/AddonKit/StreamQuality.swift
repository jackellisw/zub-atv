import Foundation

/// What the Sources list shows for a stream, read from the free text addons put in
/// `name`, `title`/`description` and the file name. Addons have no structured quality field.
public struct StreamQuality: Hashable, Sendable {
    public enum Resolution: Int, Comparable, Sendable {
        case p480 = 480, p720 = 720, p1080 = 1080, p2160 = 2160
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
        public var label: String { "\(rawValue)p" }
    }

    public enum Range: String, Sendable {
        case dolbyVision = "DV", hdr10Plus = "HDR10+", hdr = "HDR"
    }

    public enum Codec: String, Sendable {
        case hevc = "HEVC", avc = "AVC", av1 = "AV1"
    }

    public var resolution: Resolution?
    /// Dolby Vision files often carry an HDR10 base layer too, so both can appear.
    public var ranges: [Range]
    public var codec: Codec?
    /// Bytes: `behaviorHints.videoSize` when sent, else a size written in the text.
    public var size: Int64?

    public init(resolution: Resolution? = nil, ranges: [Range] = [], codec: Codec? = nil, size: Int64? = nil) {
        self.resolution = resolution; self.ranges = ranges; self.codec = codec; self.size = size
    }

    /// `2160p · DV · HDR · HEVC · 58.31 GB`, leaving out what the text did not say.
    public var label: String {
        var parts = [resolution?.label].compactMap { $0 } + ranges.map(\.rawValue) + [codec?.rawValue].compactMap { $0 }
        if let size { parts.append(size.formatted(.byteCount(style: .file))) }
        return parts.joined(separator: " · ")
    }

    /// Pre-compiled case-insensitive simple-word-boundary regexes so parsing 100+ addon streams
    /// never compiles regex engines at runtime on `@MainActor`.
    private static nonisolated(unsafe) let re2160 = try! Regex(#"\b(2160p|4k|uhd)\b"#).ignoresCase().wordBoundaryKind(.simple)
    private static nonisolated(unsafe) let re1080 = try! Regex(#"\b1080[pi]\b"#).ignoresCase().wordBoundaryKind(.simple)
    private static nonisolated(unsafe) let re720 = try! Regex(#"\b720p\b"#).ignoresCase().wordBoundaryKind(.simple)
    private static nonisolated(unsafe) let re480 = try! Regex(#"\b(480p|576p|sd)\b"#).ignoresCase().wordBoundaryKind(.simple)
    private static nonisolated(unsafe) let reDV = try! Regex(#"\b(dv|dovi|dolby ?vision)\b"#).ignoresCase().wordBoundaryKind(.simple)
    private static nonisolated(unsafe) let reHDR10Plus = try! Regex(#"\bhdr10(\+|plus)"#).ignoresCase().wordBoundaryKind(.simple)
    private static nonisolated(unsafe) let reHDR = try! Regex(#"\bhdr(10)?\b"#).ignoresCase().wordBoundaryKind(.simple)
    private static nonisolated(unsafe) let reHEVC = try! Regex(#"\b(x265|h\.?265|hevc)\b"#).ignoresCase().wordBoundaryKind(.simple)
    private static nonisolated(unsafe) let reAVC = try! Regex(#"\b(x264|h\.?264|avc)\b"#).ignoresCase().wordBoundaryKind(.simple)
    private static nonisolated(unsafe) let reAV1 = try! Regex(#"\bav1\b"#).ignoresCase().wordBoundaryKind(.simple)
    private static nonisolated(unsafe) let reSize = /(?i)(\d+(?:[.,]\d+)?)\s*(TB|GB|MB|TiB|GiB|MiB)\b/

    public init(parsing text: String, size: Int64? = nil) {
        let resolution: Resolution? =
            if text.contains(Self.re2160) { .p2160 }
            else if text.contains(Self.re1080) { .p1080 }
            else if text.contains(Self.re720) { .p720 }
            else if text.contains(Self.re480) { .p480 }
            else { nil }
        var ranges: [Range] = []
        if text.contains(Self.reDV) { ranges.append(.dolbyVision) }
        if text.contains(Self.reHDR10Plus) { ranges.append(.hdr10Plus) }
        else if text.contains(Self.reHDR) { ranges.append(.hdr) }
        let codec: Codec? =
            if text.contains(Self.reHEVC) { .hevc }
            else if text.contains(Self.reAVC) { .avc }
            else if text.contains(Self.reAV1) { .av1 }
            else { nil }
        self.init(resolution: resolution, ranges: ranges, codec: codec, size: size ?? Self.size(in: text))
    }

    /// `💾 58.31 GB`, `1,4 GB`, `700 MB`. Decimal units, matching how the label prints them.
    static func size(in text: String) -> Int64? {
        guard let match = text.firstMatch(of: Self.reSize),
              let number = Double(match.1.replacingOccurrences(of: ",", with: ".")) else { return nil }
        let unit: Double = switch match.2.uppercased().first {
        case "T": 1e12
        case "G": 1e9
        default: 1e6
        }
        return Int64(number * unit)
    }
}
