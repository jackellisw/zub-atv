import Foundation
import ZenCore

// Wire types to the details page's extras. Pure functions, so fixtures test them without a server.

package extension QueryResultDTO<ItemDTO> {
    /// People, trailers and facts from `item`, the format from `media`; both may be rows of this one answer.
    func details(item: ItemID, media: ItemID?) -> ItemDetails {
        let row = { (id: ItemID) in Items.first { $0.Id == id.rawValue } }
        return ItemDetails(
            people: row(item)?.people ?? [], format: media.flatMap(row)?.MediaSources?.format,
            trailers: row(item)?.trailers ?? .init(), facts: row(item)?.facts ?? .init()
        )
    }
}

package extension ItemDTO {
    /// Both servers turn an NFO's Kodi YouTube link into a `https://www.youtube.com/watch` page.
    var trailers: Trailers {
        Trailers(local: LocalTrailerCount ?? 0, remote: (RemoteTrailers ?? []).compactMap { $0.Url.flatMap(URL.init(string:)) })
    }

    var facts: TitleFacts {
        let status: TitleFacts.Status? = switch Status {
        case "Continuing": .continuing
        case "Ended": .ended
        default: nil
        }
        return TitleFacts(
            studios: (Studios ?? []).compactMap { $0.Name.flatMap { $0.isEmpty ? nil : $0 } },
            countries: ProductionLocations ?? [], status: status,
            endYear: status == .ended ? EndDate.map { Calendar(identifier: .gregorian).component(.year, from: $0) } : nil
        )
    }

    /// Actors in billing order, then directors, then writers. Producers, composers and
    /// the rest of the crew are left out.
    var people: [Person] {
        var seen = Set<Person>()
        let all = (People ?? []).compactMap(\.person).filter { seen.insert($0).inserted }
        return [Person.Kind.actor, .director, .writer].flatMap { kind in all.filter { $0.kind == kind } }
    }
}

package extension PersonDTO {
    var person: Person? {
        let kind: Person.Kind? = switch self.Type {
        case "Actor", "GuestStar": .actor
        case "Director": .director
        case "Writer": .writer
        default: nil
        }
        guard let kind, let Name, !Name.isEmpty else { return nil }
        let id = ItemID(rawValue: Id)
        return Person(
            id: id, name: Name, kind: kind,
            character: kind == .actor ? Role.flatMap { $0.isEmpty ? nil : $0 } : nil,
            image: PrimaryImageTag.map { ImageRef(item: id, kind: .primary, tag: $0) }
        )
    }
}

package extension [MediaSourceDTO] {
    /// The first source is the version Play starts; the others only count as versions.
    var format: MediaFormat? {
        guard let source = first, let streams = source.MediaStreams, let video = streams.first(where: { $0.Type == "Video" }) else { return nil }
        let audio = streams.filter { $0.Type == "Audio" }
        let playing = audio.first { $0.Index == source.DefaultAudioStreamIndex } ?? audio.first { $0.IsDefault == true } ?? audio.first
        return MediaFormat(
            resolution: .init(width: video.Width ?? 0, height: video.Height ?? 0),
            range: video.range, videoCodec: video.Codec ?? "",
            audio: AudioFormat.best(audio.map(\.audioFormat)),
            versions: count,
            file: MediaFile(
                name: source.Path.flatMap(Self.fileName), size: source.Size, bitrate: source.Bitrate ?? video.BitRate,
                width: video.Width, height: video.Height, frameRate: video.RealFrameRate ?? video.AverageFrameRate,
                audio: playing?.audioFormat, audioBitDepth: playing?.BitDepth
            )
        )
    }

    /// The last part of a path from a Linux, macOS or Windows server.
    static func fileName(_ path: String) -> String? {
        path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init)
    }
}

package extension MediaStreamDTO {
    /// Atmos and DTS:X are not codecs: Jellyfin names them in `AudioSpatialFormat`, and both
    /// servers in ffprobe's profile (`Dolby TrueHD + Dolby Atmos`, `DTS-HD MA + DTS:X`), which
    /// the display title repeats. The file's own track title often says so as well.
    var audioFormat: AudioFormat {
        let text = [Profile, DisplayTitle, Title].compactMap { $0?.lowercased() }.joined(separator: " | ")
        let atmos = AudioSpatialFormat == "DolbyAtmos" || text.contains("atmos")
        let dtsX = AudioSpatialFormat == "DTSX" || text.contains("dts:x") || text.contains("dts-x")
        let codec: AudioFormat.Codec = switch (Codec ?? "").lowercased() {
        case "truehd", "mlp": .trueHD(atmos: atmos)
        case "eac3": .eac3(atmos: atmos)
        case "ac3": .ac3
        case "dts", "dca": dtsX ? .dtsX : text.contains("dts-hd ma") || Profile?.lowercased() == "ma" ? .dtsHDMA : .dts
        case "flac": .flac
        case "aac": .aac
        case "opus": .opus
        case let codec where codec.hasPrefix("pcm"): .pcm
        case let codec: .other(codec)
        }
        return AudioFormat(codec: codec, channels: Channels)
    }
}
