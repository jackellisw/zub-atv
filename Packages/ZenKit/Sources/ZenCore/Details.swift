import Foundation

/// What the details page shows beyond the cached row: who made the title and what its file is.
/// Fetched when the page opens, never during library sync.
public struct ItemDetails: Hashable, Sendable {
    /// Actors in billing order, then directors, then writers.
    public var people: [Person]
    /// Nil for an item with no file, such as a series with no episodes.
    public var format: MediaFormat?
    public var trailers: Trailers
    public var facts: TitleFacts

    public init(people: [Person] = [], format: MediaFormat? = nil, trailers: Trailers = .init(), facts: TitleFacts = .init()) {
        self.people = people; self.format = format; self.trailers = trailers; self.facts = facts
    }
}

/// What the server says about a title beyond its library row: who made it, where, and for a
/// show, whether it is still running. Empty where the server's metadata says nothing.
public struct TitleFacts: Hashable, Sendable {
    public enum Status: String, Hashable, Sendable { case continuing, ended }

    /// Studios for a movie, networks for a show.
    public var studios: [String]
    public var countries: [String]
    public var status: Status?
    /// The year a show ended.
    public var endYear: Int?

    public init(studios: [String] = [], countries: [String] = [], status: Status? = nil, endYear: Int? = nil) {
        self.studios = studios; self.countries = countries; self.status = status; self.endYear = endYear
    }
}

public struct Person: Hashable, Codable, Sendable, Identifiable {
    public enum Kind: String, Hashable, Codable, Sendable { case actor, director, writer }

    /// The server's person item; titles featuring them are found by it.
    public var id: ItemID
    public var name: String
    public var kind: Kind
    /// The character an actor plays. Nil for crew.
    public var character: String?
    public var image: ImageRef?

    public init(id: ItemID, name: String, kind: Kind, character: String? = nil, image: ImageRef? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.character = character; self.image = image
    }

    /// What goes under the name: the character, or the job.
    public var role: String? {
        switch kind {
        case .actor: character
        case .director: "Director"
        case .writer: "Writer"
        }
    }

    /// Up to two initials, for a person with no photo.
    public var initials: String {
        String(name.split(separator: " ").prefix(2).compactMap(\.first)).uppercased()
    }
}

/// What a title's file is: badges beside its facts, and the file itself for the page's footer.
public struct MediaFormat: Hashable, Codable, Sendable {
    public enum Resolution: String, Hashable, Codable, Sendable {
        case sd, hd, uhd

        /// By either side, so a 2.39:1 4K film (3840x1600) still counts as 4K.
        public init(width: Int, height: Int) {
            self = if width >= 3200 || height >= 1800 { .uhd } else if width >= 1200 || height >= 700 { .hd } else { .sd }
        }
    }

    public var resolution: Resolution
    public var range: DynamicRange
    public var videoCodec: String
    /// The best audio track the file has; nil for a silent file.
    public var audio: AudioFormat?
    /// How many versions of the title the server has (a 4K and a 1080p file, say).
    public var versions: Int
    public var file: MediaFile

    public init(resolution: Resolution, range: DynamicRange, videoCodec: String, audio: AudioFormat?, versions: Int = 1, file: MediaFile = .init()) {
        self.resolution = resolution; self.range = range; self.videoCodec = videoCodec; self.audio = audio; self.versions = versions
        self.file = file
    }

    /// The badges in the order they are shown: resolution, dynamic range, audio, versions.
    public var badges: [String] {
        var badges = [resolution.badge]
        if let range = range.badge { badges.append(range) }
        if let audio { badges.append(audio.badge) }
        if versions > 1 { badges.append("\(versions) Versions") }
        return badges
    }

    /// The badges worth a place beside a title, at most two: 4K, a high dynamic range, then
    /// immersive audio. HD, SD, channel layouts and versions are left to the file's footer.
    public var highlights: [String] {
        let immersive: String? = switch audio?.codec {
        case .trueHD(atmos: true), .eac3(atmos: true), .dtsX: audio?.badge
        default: nil
        }
        return Array([resolution == .uhd ? resolution.badge : nil, range.badge, immersive].compactMap { $0 }.prefix(2))
    }

    /// The footer's line, as Infuse writes it: "2.7 GB  H.264  (1080p)  E-AC3 2.0  8.7 Mbps  23.976 fps".
    /// What the server did not say is left out.
    public var fileFacts: [String] {
        [
            file.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) },
            videoCodec.isEmpty ? nil : Self.videoName(videoCodec),
            file.lines.map { "(\($0)p)" },
            file.audio.map { $0.name(bitDepth: file.audioBitDepth) },
            file.bitrate.map(Self.bitrate),
            file.frameRate.map { "\($0.formatted(.number.precision(.fractionLength(0...3)).locale(Locale(identifier: "en_US_POSIX")))) fps" },
        ].compactMap { $0 }
    }

    static func videoName(_ codec: String) -> String {
        switch codec.lowercased() {
        case "h264", "avc": "H.264"
        case "hevc", "h265": "HEVC"
        case "av1": "AV1"
        case "vp9": "VP9"
        case "vp8": "VP8"
        case "mpeg2video": "MPEG-2"
        case "mpeg4": "MPEG-4"
        case "vc1": "VC-1"
        case let other: other.uppercased()
        }
    }

    static func bitrate(_ bits: Int) -> String {
        bits >= 1_000_000
            ? "\((Double(bits) / 1_000_000).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US_POSIX")))) Mbps"
            : "\(bits / 1000) kbps"
    }
}

/// The file Play starts, as the details page's footer describes it. Every field is what the
/// server reported, nil where it said nothing.
public struct MediaFile: Hashable, Codable, Sendable {
    /// The file's own name, without its folders: "Test Pattern (2020).mkv".
    public var name: String?
    /// Bytes.
    public var size: Int64?
    /// Bits per second, the whole file.
    public var bitrate: Int?
    public var width: Int?
    public var height: Int?
    public var frameRate: Double?
    /// The audio track Play starts with, which is not always the one the badges name.
    public var audio: AudioFormat?
    public var audioBitDepth: Int?

    public init(
        name: String? = nil, size: Int64? = nil, bitrate: Int? = nil, width: Int? = nil, height: Int? = nil,
        frameRate: Double? = nil, audio: AudioFormat? = nil, audioBitDepth: Int? = nil
    ) {
        self.name = name; self.size = size; self.bitrate = bitrate; self.width = width; self.height = height
        self.frameRate = frameRate; self.audio = audio; self.audioBitDepth = audioBitDepth
    }

    /// The lines a broadcast name gives it, by either side as `Resolution` does: a 1920x800
    /// film is 1080p.
    public var lines: Int? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        if width >= 3200 || height >= 1800 { return 2160 }
        if width >= 1800 || height >= 1000 { return 1080 }
        if width >= 1200 || height >= 700 { return 720 }
        return height
    }
}

public struct AudioFormat: Hashable, Codable, Sendable {
    /// Atmos rides on TrueHD or E-AC-3 and DTS:X on DTS-HD, so each is a case of its carrier.
    public enum Codec: Hashable, Codable, Sendable {
        case trueHD(atmos: Bool)
        case eac3(atmos: Bool)
        case dtsX
        case dtsHDMA
        case dts
        case ac3
        case flac
        case pcm
        case aac
        case opus
        case other(String)
    }

    public var codec: Codec
    public var channels: Int?

    public init(codec: Codec, channels: Int?) { self.codec = codec; self.channels = channels }

    /// The track worth a badge: immersive formats first, then lossless, then lossy; more
    /// channels break ties.
    public static func best(_ tracks: [AudioFormat]) -> AudioFormat? {
        tracks.max { ($0.codec.rank, $0.channels ?? 0) < ($1.codec.rank, $1.channels ?? 0) }
    }

    /// "Dolby Atmos" and "DTS:X" alone; a lossless codec with its layout ("TrueHD 7.1");
    /// a lossy one as its layout only ("5.1"), which is what a viewer cares about there.
    public var badge: String {
        switch codec {
        case .trueHD(atmos: true), .eac3(atmos: true): return "Dolby Atmos"
        case .dtsX: return "DTS:X"
        default: break
        }
        let name: String? = switch codec {
        case .trueHD: "TrueHD"
        case .dtsHDMA: "DTS-HD MA"
        case .dts: "DTS"
        case .flac: "FLAC"
        case .pcm: "PCM"
        default: nil
        }
        return [name, layout].compactMap { $0 }.joined(separator: " ")
    }

    /// The codec, a lossless one's bit depth, then the layout: "E-AC3 2.0", "FLAC 24-bit 5.1",
    /// "TrueHD Atmos 7.1".
    public func name(bitDepth: Int?) -> String {
        let codec: String = switch self.codec {
        case .trueHD(let atmos): atmos ? "TrueHD Atmos" : "TrueHD"
        case .eac3(let atmos): atmos ? "E-AC3 Atmos" : "E-AC3"
        case .dtsX: "DTS:X"
        case .dtsHDMA: "DTS-HD MA"
        case .dts: "DTS"
        case .ac3: "AC3"
        case .flac: "FLAC"
        case .pcm: "PCM"
        case .aac: "AAC"
        case .opus: "Opus"
        case .other(let name): name.uppercased()
        }
        let lossless = switch self.codec {
        case .trueHD, .dtsX, .dtsHDMA, .flac, .pcm: true
        default: false
        }
        let depth = lossless ? bitDepth.map { "\($0)-bit" } : nil
        return [codec, depth, layout].compactMap { $0 }.joined(separator: " ")
    }

    /// 8 channels is 7.1, 6 is 5.1, 2 is 2.0.
    public var layout: String? {
        guard let channels, channels > 0 else { return nil }
        if channels == 1 { return "Mono" }
        if channels <= 3 { return "\(channels).0" }
        return "\(channels - 1).1"
    }
}

private extension AudioFormat.Codec {
    var rank: Int {
        switch self {
        case .trueHD(atmos: true): 10
        case .eac3(atmos: true): 9
        case .dtsX: 8
        case .trueHD: 7
        case .dtsHDMA: 6
        case .flac, .pcm: 5
        case .eac3: 4
        case .dts: 3
        case .ac3: 2
        case .aac, .opus: 1
        case .other: 0
        }
    }
}

private extension MediaFormat.Resolution {
    var badge: String {
        switch self {
        case .sd: "SD"
        case .hd: "HD"
        case .uhd: "4K"
        }
    }
}

private extension DynamicRange {
    var badge: String? {
        switch self {
        case .sdr: nil
        case .hdr10: "HDR10"
        case .hdr10Plus: "HDR10+"
        case .hlg: "HLG"
        case .dolbyVision: "Dolby Vision"
        }
    }
}
