import Foundation

// The servers' JSON as it arrives. Property names match the PascalCase wire keys,
// so no coding keys are needed. Nothing outside this package sees these types.

package struct QueryResultDTO<Item: Decodable>: Decodable {
    package var Items: [Item]
}

package struct UserDataDTO: Decodable, Sendable {
    package var Played: Bool?
    package var PlaybackPositionTicks: Int64?
    package var LastPlayedDate: Date?
    package var IsFavorite: Bool?
    package var UnplayedItemCount: Int?
}

/// Lean DTO for incremental fingerprint sweeps (3 fields instead of 42).
package struct FingerprintDTO: Decodable, Sendable {
    package var Id: String
    package var Etag: String?
    package var UserData: UserDataDTO?
}

package struct ItemDTO: Decodable, Sendable {
    package var Id: String
    package var Name: String?
    package var `Type`: String?
    package var CollectionType: String?
    package var SortName: String?
    package var Overview: String?
    package var ProductionYear: Int?
    package var PremiereDate: Date?
    package var RunTimeTicks: Int64?
    package var OfficialRating: String?
    package var CommunityRating: Double?
    package var CriticRating: Double?
    package var Genres: [String]?
    package var ProviderIds: [String: String]?
    /// Asked for only by the details page, like `People`.
    package var Studios: [NameDTO]?
    package var ProductionLocations: [String]?
    /// A show's run: `Continuing` or `Ended`.
    package var Status: String?
    package var EndDate: Date?
    package var DateCreated: Date?
    package var Etag: String?
    package var UserData: UserDataDTO?

    package var SeriesId: String?
    package var SeriesName: String?
    package var SeasonId: String?
    package var IndexNumber: Int?
    package var ParentIndexNumber: Int?

    package var ImageTags: [String: String]?
    package var BackdropImageTags: [String]?
    package var SeriesPrimaryImageTag: String?
    package var ParentPrimaryImageItemId: String?
    package var ParentPrimaryImageTag: String?
    package var ParentBackdropItemId: String?
    package var ParentBackdropImageTags: [String]?
    package var ParentLogoItemId: String?
    package var ParentLogoImageTag: String?
    package var ParentThumbItemId: String?
    package var ParentThumbImageTag: String?

    package var Chapters: [ChapterDTO]?
    /// Asked for only by the details page; heavy, so never in library rows.
    package var People: [PersonDTO]?
    package var MediaSources: [MediaSourceDTO]?
    package var LocalTrailerCount: Int?
    package var RemoteTrailers: [MediaURLDTO]?
    /// Jellyfin only. Media source id, then thumbnail width, then the sheet layout.
    package var Trickplay: [String: [String: TrickplayInfoDTO]]?
}

package struct NameDTO: Decodable, Sendable {
    package var Name: String?
}

package struct PersonDTO: Decodable, Sendable {
    package var Id: String
    package var Name: String?
    /// The character, for an actor. Jellyfin sends an empty string for crew; Emby leaves it out.
    package var Role: String?
    /// `Actor`, `GuestStar`, `Director`, `Writer`, `Producer`, `Composer` and others.
    package var `Type`: String?
    package var PrimaryImageTag: String?
}

/// A link to something elsewhere, such as a YouTube trailer.
package struct MediaURLDTO: Decodable, Sendable {
    package var Url: String?
    package var Name: String?
}

package struct ChapterDTO: Decodable, Sendable {
    package var StartPositionTicks: Int64
    package var Name: String?
    /// Emby only: `Chapter`, `IntroStart`, `IntroEnd` or `CreditsStart`.
    package var MarkerType: String?
}

package struct TrickplayInfoDTO: Decodable, Sendable {
    package var Width: Int
    package var Height: Int
    package var TileWidth: Int
    package var TileHeight: Int
    package var ThumbnailCount: Int
    /// Milliseconds between thumbnails.
    package var Interval: Int
}

package struct PlaybackInfoResponseDTO: Decodable {
    package var MediaSources: [MediaSourceDTO]?
    package var PlaySessionId: String?
    package var ErrorCode: String?

    package init(MediaSources: [MediaSourceDTO]? = nil, PlaySessionId: String? = nil, ErrorCode: String? = nil) {
        self.MediaSources = MediaSources; self.PlaySessionId = PlaySessionId; self.ErrorCode = ErrorCode
    }
}

package struct MediaSourceDTO: Decodable {
    package var Id: String
    /// Where the server keeps the file, in its own file system: `/media/Movies/Title (2020)/Title (2020).mkv`.
    package var Path: String?
    package var Container: String?
    package var Size: Int64?
    /// Bits per second, the whole file.
    package var Bitrate: Int?
    package var RunTimeTicks: Int64?
    package var DefaultAudioStreamIndex: Int?
    package var DefaultSubtitleStreamIndex: Int?
    package var MediaStreams: [MediaStreamDTO]?

    package init(
        Id: String, Container: String? = nil, Size: Int64? = nil, RunTimeTicks: Int64? = nil,
        DefaultAudioStreamIndex: Int? = nil, DefaultSubtitleStreamIndex: Int? = nil, MediaStreams: [MediaStreamDTO]? = nil
    ) {
        self.Id = Id; self.Container = Container; self.Size = Size; self.RunTimeTicks = RunTimeTicks
        self.DefaultAudioStreamIndex = DefaultAudioStreamIndex; self.DefaultSubtitleStreamIndex = DefaultSubtitleStreamIndex
        self.MediaStreams = MediaStreams
    }
}

package struct MediaStreamDTO: Decodable {
    package var Index: Int
    package var `Type`: String
    package var Codec: String?
    package var Language: String?
    package var Title: String?
    package var DisplayTitle: String?
    /// For audio, the codec's variant as ffprobe names it: `Dolby TrueHD + Dolby Atmos`,
    /// `DTS-HD MA`, `DTS-HD MA + DTS:X`, `LC`.
    package var Profile: String?
    /// Jellyfin only: `None`, `DolbyAtmos` or `DTSX`.
    package var AudioSpatialFormat: String?
    package var IsDefault: Bool?
    package var IsForced: Bool?
    package var IsExternal: Bool?
    package var DeliveryUrl: String?
    package var IsExternalUrl: Bool?
    package var Channels: Int?
    package var Width: Int?
    package var Height: Int?
    package var RealFrameRate: Double?
    package var AverageFrameRate: Double?
    package var BitDepth: Int?
    package var BitRate: Int?
    /// Jellyfin's dynamic range: `SDR`, `HDR10`, `DOVIWithHDR10` and so on.
    package var VideoRangeType: String?
    package var ColorTransfer: String?
    package var DvProfile: Int?
    /// Emby's dynamic range: `None`, `Hdr10`, `Hdr10Plus`, `HyperLogGamma` or `DolbyVision`,
    /// with the Dolby Vision profile and fallback in the subtype (`DoviProfile81`).
    package var ExtendedVideoType: String?
    package var ExtendedVideoSubType: String?

    package init(
        Index: Int, Type: String, Codec: String? = nil, Language: String? = nil, Title: String? = nil,
        DisplayTitle: String? = nil, Profile: String? = nil, AudioSpatialFormat: String? = nil, IsDefault: Bool? = nil, IsForced: Bool? = nil, IsExternal: Bool? = nil,
        DeliveryUrl: String? = nil, IsExternalUrl: Bool? = nil, Channels: Int? = nil, Width: Int? = nil,
        Height: Int? = nil, RealFrameRate: Double? = nil, AverageFrameRate: Double? = nil, BitDepth: Int? = nil,
        BitRate: Int? = nil, VideoRangeType: String? = nil, ColorTransfer: String? = nil, DvProfile: Int? = nil,
        ExtendedVideoType: String? = nil, ExtendedVideoSubType: String? = nil
    ) {
        self.Index = Index; self.Type = Type; self.Codec = Codec; self.Language = Language; self.Title = Title
        self.DisplayTitle = DisplayTitle; self.Profile = Profile; self.AudioSpatialFormat = AudioSpatialFormat
        self.IsDefault = IsDefault; self.IsForced = IsForced; self.IsExternal = IsExternal
        self.DeliveryUrl = DeliveryUrl; self.IsExternalUrl = IsExternalUrl; self.Channels = Channels; self.Width = Width
        self.Height = Height; self.RealFrameRate = RealFrameRate; self.AverageFrameRate = AverageFrameRate
        self.BitDepth = BitDepth; self.BitRate = BitRate; self.VideoRangeType = VideoRangeType
        self.ColorTransfer = ColorTransfer; self.DvProfile = DvProfile
        self.ExtendedVideoType = ExtendedVideoType; self.ExtendedVideoSubType = ExtendedVideoSubType
    }
}

/// Jellyfin only.
package struct MediaSegmentDTO: Decodable {
    package var `Type`: String
    package var StartTicks: Int64
    package var EndTicks: Int64
}

package struct PublicSystemInfoDTO: Decodable {
    package var Id: String
    package var ServerName: String?
    package var Version: String?
    /// Jellyfin only.
    package var ProductName: String?
}

package struct AuthenticationResultDTO: Decodable {
    package struct User: Decodable {
        package var Id: String
        package var Name: String
    }
    package var AccessToken: String
    package var ServerId: String?
    package var User: User
}

package struct DiscoveryReplyDTO: Decodable {
    package var Address: String
    package var Id: String
    package var Name: String?
}

// Request bodies.

struct AuthenticateByNameDTO: Encodable {
    var Username: String
    var Pw: String
}

struct PlaybackInfoRequestDTO: Encodable {
    struct DeviceProfile: Encodable {
        struct DirectPlay: Encodable { var `Type` = "Video" }
        struct Subtitle: Encodable { var Format: String; var Method: String }
        var Name = "Zen Media"
        var MaxStreamingBitrate = 1_000_000_000
        var MaxStaticBitrate = 1_000_000_000
        /// One profile with no container or codecs matches every file.
        var DirectPlayProfiles = [DirectPlay()]
        var TranscodingProfiles: [String] = []
        var ContainerProfiles: [String] = []
        var CodecProfiles: [String] = []
        var SubtitleProfiles: [Subtitle] =
            ["srt", "subrip", "ass", "ssa", "vtt"].map { Subtitle(Format: $0, Method: "External") }
            + ["subrip", "ass", "ssa", "pgssub", "dvdsub", "dvbsub"].map { Subtitle(Format: $0, Method: "Embed") }
    }
    var MaxStreamingBitrate = 1_000_000_000
    var EnableDirectPlay = true
    var EnableDirectStream = false
    var EnableTranscoding = false
    var AutoOpenLiveStream = true
    var DeviceProfile = DeviceProfile()
}

/// Emby rejects a start report without `PlaySessionId`; PlaybackInfo always supplies one.
struct PlaybackReportDTO: Encodable {
    var ItemId: String
    var MediaSourceId: String
    var PlaySessionId: String?
    var PositionTicks: Int64
    var IsPaused: Bool?
    var PlayMethod: String?
    var CanSeek: Bool?
}
