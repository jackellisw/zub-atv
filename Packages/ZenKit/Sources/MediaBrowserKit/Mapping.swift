import Foundation
import ZenCore

// Wire types to ZenCore types. Pure functions, so fixtures test them without a server.

package extension ItemDTO {
    var kind: ItemKind? {
        switch self.Type {
        case "Movie": .movie
        case "Series": .series
        case "Season": .season
        case "Episode": .episode
        default: nil
        }
    }

    var library: Library? {
        let kind: LibraryKind? = switch CollectionType {
        case "movies": .movies
        case "tvshows": .shows
        default: nil
        }
        guard let kind else { return nil }
        return Library(id: ItemID(rawValue: Id), name: Name ?? "", kind: kind)
    }

    /// Nil for item types the app does not show (folders, trailers, music).
    func mediaItem(library: ItemID? = nil) -> MediaItem? {
        guard let kind else { return nil }
        return MediaItem(
            id: ItemID(rawValue: Id), kind: kind, library: library, placement: placement(kind),
            name: Name ?? "", sortName: SortName, overview: Overview, year: ProductionYear,
            premiereDate: PremiereDate, runtime: RunTimeTicks.map(Wire.seconds), officialRating: OfficialRating,
            communityRating: CommunityRating, criticRating: CriticRating, genres: Genres ?? [],
            providerIDs: ProviderIds ?? [:], images: images, dateAdded: DateCreated, etag: Etag,
            userData: UserData?.userData ?? .init()
        )
    }

    var fingerprint: ItemFingerprint {
        ItemFingerprint(id: ItemID(rawValue: Id), etag: Etag, userData: UserData?.userData ?? .init())
    }

    private func placement(_ kind: ItemKind) -> Placement {
        switch kind {
        case .movie, .series:
            return .standalone
        case .season:
            guard let SeriesId else { return .standalone }
            return .season(seriesID: ItemID(rawValue: SeriesId), number: IndexNumber)
        case .episode:
            guard let SeriesId else { return .standalone }
            return .episode(.init(
                seriesID: ItemID(rawValue: SeriesId), seriesName: SeriesName ?? "",
                seasonID: SeasonId.map(ItemID.init(rawValue:)), season: ParentIndexNumber, number: IndexNumber
            ))
        }
    }

    /// Own tags first; episodes and seasons fall back to their series' artwork.
    var images: ImageTags {
        var tags: [ImageKind: String] = [:]
        if let raw = ImageTags {
            if let v = raw["Primary"] { tags[.primary] = v }
            if let v = raw["Thumb"] { tags[.thumb] = v }
            if let v = raw["Logo"] { tags[.logo] = v }
        }
        if let v = BackdropImageTags?.first { tags[.backdrop] = v }

        var parents: [ImageKind: ImageRef] = [:]
        func parent(_ kind: ImageKind, _ item: String?, _ tag: String?) {
            guard parents[kind] == nil, let item, let tag else { return }
            parents[kind] = ImageRef(item: ItemID(rawValue: item), kind: kind, tag: tag)
        }
        parent(.primary, ParentPrimaryImageItemId, ParentPrimaryImageTag)
        parent(.primary, SeriesId, SeriesPrimaryImageTag)
        parent(.backdrop, ParentBackdropItemId, ParentBackdropImageTags?.first)
        parent(.logo, ParentLogoItemId, ParentLogoImageTag)
        parent(.thumb, ParentThumbItemId, ParentThumbImageTag)
        return ZenCore.ImageTags(tags: tags, parentTags: parents)
    }
}

package extension FingerprintDTO {
    var fingerprint: ItemFingerprint {
        ItemFingerprint(id: ItemID(rawValue: Id), etag: Etag, userData: UserData?.userData ?? .init())
    }
}

extension ImageKind {
    var wireName: String {
        switch self {
        case .primary: "Primary"
        case .backdrop: "Backdrop"
        case .thumb: "Thumb"
        case .logo: "Logo"
        }
    }
}

extension UserDataDTO {
    var userData: ZenCore.UserData {
        ZenCore.UserData(
            played: Played ?? false, position: PlaybackPositionTicks.map(Wire.seconds) ?? 0,
            lastPlayed: LastPlayedDate, favorite: IsFavorite ?? false, unplayedCount: UnplayedItemCount
        )
    }
}

package extension MediaStreamDTO {
    var range: DynamicRange {
        switch VideoRangeType {
        case "SDR": return .sdr
        case "HDR10": return .hdr10
        case "HDR10Plus": return .hdr10Plus
        case "HLG": return .hlg
        case "DOVI": return .dolbyVision(profile: DvProfile ?? 5, compatibleWith: nil)
        case "DOVIWithHDR10", "DOVIWithHDR10Plus": return .dolbyVision(profile: DvProfile ?? 8, compatibleWith: .hdr10)
        case "DOVIWithHLG": return .dolbyVision(profile: DvProfile ?? 8, compatibleWith: .hlg)
        case "DOVIWithSDR": return .dolbyVision(profile: DvProfile ?? 8, compatibleWith: .sdr)
        case "DOVIWithEL", "DOVIWithELHDR10Plus": return .dolbyVision(profile: DvProfile ?? 7, compatibleWith: .hdr10)
        default: break
        }
        switch ExtendedVideoType {
        case "Hdr10": return .hdr10
        case "Hdr10Plus": return .hdr10Plus
        case "HyperLogGamma": return .hlg
        case "DolbyVision": return embyDolbyVision
        default: break
        }
        // Unknown, DOVIInvalid or Emby's None: describe the base layer from its transfer curve.
        switch ColorTransfer {
        case "smpte2084": return .hdr10
        case "arib-std-b67": return .hlg
        default: return .sdr
        }
    }

    /// `DoviProfile81` is profile 8 with compatibility id 1. The id names the fallback layer:
    /// 1 HDR10, 2 SDR, 4 HLG, 6 HDR10 under a profile 7 enhancement layer, 0 none.
    private var embyDolbyVision: DynamicRange {
        let digits = (ExtendedVideoSubType ?? "").compactMap(\.wholeNumberValue)
        guard digits.count == 2 else { return .dolbyVision(profile: 5, compatibleWith: nil) }
        let fallback: DynamicRange.Fallback? = switch digits[1] {
        case 1, 6: .hdr10
        case 2: .sdr
        case 4: .hlg
        default: nil
        }
        return .dolbyVision(profile: digits[0], compatibleWith: fallback)
    }

    var videoTrack: VideoTrack {
        VideoTrack(
            codec: Codec ?? "", width: Width ?? 0, height: Height ?? 0,
            frameRate: RealFrameRate ?? AverageFrameRate, bitDepth: BitDepth, range: range, bitrate: BitRate
        )
    }

    // Titles are the file's own. DisplayTitle is Jellyfin's summary of language, codec and
    // channels, which the player already shows from the fields themselves.
    func audioTrack(index: Int, defaultIndex: Int?) -> AudioTrack {
        AudioTrack(
            index: index, language: Language, title: Title, codec: Codec ?? "",
            channels: Channels, isDefault: defaultIndex.map { $0 == Index } ?? (IsDefault ?? false)
        )
    }

    func subtitleTrack(index: Int, defaultIndex: Int?, externalURL: URL?) -> SubtitleTrack {
        SubtitleTrack(
            index: index, language: Language, title: Title, codec: Codec ?? "",
            isDefault: defaultIndex.map { $0 == Index } ?? (IsDefault ?? false),
            isForced: IsForced ?? false, externalURL: externalURL
        )
    }
}

package extension MediaSegmentDTO {
    var segment: MediaSegment? {
        let kind: MediaSegment.Kind? = switch self.Type {
        case "Intro": .intro
        case "Outro": .outro
        case "Recap": .recap
        case "Preview": .preview
        case "Commercial": .commercial
        default: nil
        }
        return kind.map { MediaSegment(kind: $0, start: Wire.seconds(StartTicks), end: Wire.seconds(EndTicks)) }
    }
}

package extension [ChapterDTO] {
    /// Real chapters, without Emby's intro and credits markers.
    var chapters: [Chapter] {
        filter { ($0.MarkerType ?? "Chapter") == "Chapter" }.map { Chapter(start: Wire.seconds($0.StartPositionTicks), name: $0.Name) }
    }

    /// Emby's markers as segments: the intro runs from `IntroStart` to `IntroEnd`, the
    /// credits from `CreditsStart` to the end.
    func markerSegments(runtime: TimeInterval?) -> [MediaSegment] {
        func marker(_ type: String) -> TimeInterval? {
            first { $0.MarkerType == type }.map { Wire.seconds($0.StartPositionTicks) }
        }
        var segments: [MediaSegment] = []
        if let start = marker("IntroStart"), let end = marker("IntroEnd"), end > start {
            segments.append(MediaSegment(kind: .intro, start: start, end: end))
        }
        if let start = marker("CreditsStart"), let runtime, runtime > start {
            segments.append(MediaSegment(kind: .outro, start: start, end: runtime))
        }
        return segments
    }
}

package extension Connection {
    /// Joins the item (chapters, trickplay, resume point), the direct-play answer and the
    /// skip segments into what the player needs. Jellyfin's segments arrive separately;
    /// Emby's are markers among the chapters.
    func playbackSource(item: ItemDTO, info: PlaybackInfoResponseDTO, segments: [MediaSegmentDTO]) throws -> PlaybackSource {
        guard let source = info.MediaSources?.first, info.ErrorCode == nil else {
            throw MediaBrowserError.noDirectPlaySource(info.ErrorCode)
        }
        let streams = source.MediaStreams ?? []
        let runtime = (source.RunTimeTicks ?? item.RunTimeTicks).map(Wire.seconds)
        let chapters = item.Chapters ?? []
        let index = Self.playerIndexes(streams)
        var query = ["static": "true", "mediaSourceId": source.Id]
        query["playSessionId"] = info.PlaySessionId
        let file = keyedURL("/Videos/\(item.Id)/stream", query)

        return PlaybackSource(
            url: file,
            origin: .server(item: ItemID(rawValue: item.Id), mediaSourceID: source.Id, playSessionID: info.PlaySessionId),
            title: title(item),
            seriesID: item.kind == .episode ? item.SeriesId.map(ItemID.init(rawValue:)) : nil,
            container: source.Container,
            runtime: runtime,
            video: streams.first { $0.Type == "Video" }?.videoTrack,
            audio: streams.filter { $0.Type == "Audio" }.map {
                $0.audioTrack(index: index[$0.Index] ?? $0.Index, defaultIndex: source.DefaultAudioStreamIndex)
            },
            subtitles: streams.filter { $0.Type == "Subtitle" }.map {
                $0.subtitleTrack(
                    index: index[$0.Index] ?? $0.Index,
                    defaultIndex: source.DefaultSubtitleStreamIndex,
                    externalURL: $0.IsExternal == true ? subtitleURL($0, item: item.Id, source: source.Id) : nil
                )
            },
            chapters: chapters.chapters,
            segments: (segments.compactMap(\.segment) + chapters.markerSegments(runtime: runtime)).sorted { $0.start < $1.start },
            trickplay: trickplay(item.Trickplay?[source.Id], item: item.Id, source: source.Id),
            startPosition: item.UserData?.PlaybackPositionTicks.map(Wire.seconds) ?? 0,
            fileSize: source.Size,
            native: nativeSource(item: item.Id, source: source, playSessionID: info.PlaySessionId, file: file, index: index)
        )
    }

    /// Jellyfin numbers sidecar subtitles first and shifts the file's own streams up by as many,
    /// but the player selects embedded streams by their index in the file. So each embedded
    /// stream gets its file index back, and sidecars are numbered after the file's streams.
    static func playerIndexes(_ streams: [MediaStreamDTO]) -> [Int: Int] {
        let sidecars = streams.filter { $0.IsExternal == true }.map(\.Index).sorted()
        var indexes: [Int: Int] = [:]
        for stream in streams where stream.IsExternal != true {
            indexes[stream.Index] = stream.Index - sidecars.count { $0 < stream.Index }
        }
        let next = (indexes.values.max() ?? -1) + 1
        for (offset, sidecar) in sidecars.enumerated() {
            indexes[sidecar] = next + offset
        }
        return indexes
    }

    private func title(_ item: ItemDTO) -> String {
        let name = item.Name ?? ""
        guard item.kind == .episode, let series = item.SeriesName else { return name }
        let number = [item.ParentIndexNumber.map { "S\($0)" }, item.IndexNumber.map { "E\($0)" }].compactMap { $0 }.joined()
        return [series, number, name].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Sidecar files only; mpv reads embedded subtitles from the stream itself.
    private func subtitleURL(_ stream: MediaStreamDTO, item: String, source: String) -> URL? {
        if stream.IsExternalUrl == true, let remote = stream.DeliveryUrl { return URL(string: remote) }
        let format = stream.Codec == "subrip" ? "srt" : (stream.Codec ?? "srt")
        return keyedURL("/Videos/\(item)/\(source)/Subtitles/\(stream.Index)/0/Stream.\(format)")
    }

    /// The width closest to 320 keeps sheets small while staying sharp on a 1080p overlay.
    private func trickplay(_ widths: [String: TrickplayInfoDTO]?, item: String, source: String) -> TrickplayManifest? {
        guard let (width, info) = widths?.min(by: { abs((Int($0.key) ?? 0) - 320) < abs((Int($1.key) ?? 0) - 320) }) else {
            return nil
        }
        let sample = keyedURL("/Videos/\(item)/Trickplay/\(width)/0.jpg", ["mediaSourceId": source]).absoluteString
        let template = sample.replacingOccurrences(of: "/0.jpg?", with: "/{sheet}.jpg?")
        return TrickplayManifest(
            thumbnailWidth: info.Width, thumbnailHeight: info.Height, columns: info.TileWidth, rows: info.TileHeight,
            count: info.ThumbnailCount, interval: Double(info.Interval) / 1000, sheetURLTemplate: template
        )
    }
}
