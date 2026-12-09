import Foundation

/// What the details page shows beyond the cached row: who made the title and what its file is.
/// Fetched when the page opens, never during library sync.
public struct ItemDetails: Hashable, Sendable {
    /// Actors in billing order, then directors, then writers.
    public var people: [Person]
    /// Nil for an item with no file, such as a series with no episodes.
    public var format: MediaFormat?
    public var trailers: Trailers

    public init(people: [Person] = [], format: MediaFormat? = nil, trailers: Trailers = .init()) {
        self.people = people; self.format = format; self.trailers = trailers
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

/// What a title's file is, for the badges beside its facts.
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

    public init(resolution: Resolution, range: DynamicRange, videoCodec: String, audio: AudioFormat?, versions: Int = 1) {
        self.resolution = resolution; self.range = range; self.videoCodec = videoCodec; self.audio = audio; self.versions = versions
    }

    /// The badges in the order they are shown: resolution, dynamic range, audio, versions.
    public var badges: [String] {
        var badges = [resolution.badge]
        if let range = range.badge { badges.append(range) }
        if let audio { badges.append(audio.badge) }
        if versions > 1 { badges.append("\(versions) Versions") }
        return badges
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
