import Foundation

// Jellyfin's JSON as it arrives. Property names match the PascalCase wire keys,
// so no coding keys are needed. Nothing outside this module sees these types.

struct QueryResultDTO<Item: Decodable>: Decodable {
    var Items: [Item]
    var TotalRecordCount: Int?
}

struct UserDataDTO: Decodable {
    var Played: Bool?
    var PlaybackPositionTicks: Int64?
    var LastPlayedDate: Date?
    var IsFavorite: Bool?
    var UnplayedItemCount: Int?
}

struct ItemDTO: Decodable {
    var Id: String
    var Name: String?
    var `Type`: String?
    var CollectionType: String?
    var SortName: String?
    var Overview: String?
    var ProductionYear: Int?
    var PremiereDate: Date?
    var RunTimeTicks: Int64?
    var OfficialRating: String?
    var CommunityRating: Double?
    var CriticRating: Double?
    var Genres: [String]?
    var ProviderIds: [String: String]?
    var DateCreated: Date?
    var Etag: String?
    var UserData: UserDataDTO?

    var SeriesId: String?
    var SeriesName: String?
    var SeasonId: String?
    var IndexNumber: Int?
    var ParentIndexNumber: Int?

    var ImageTags: [String: String]?
    var BackdropImageTags: [String]?
    var SeriesPrimaryImageTag: String?
    var ParentPrimaryImageItemId: String?
    var ParentPrimaryImageTag: String?
    var ParentBackdropItemId: String?
    var ParentBackdropImageTags: [String]?
    var ParentLogoItemId: String?
    var ParentLogoImageTag: String?
    var ParentThumbItemId: String?
    var ParentThumbImageTag: String?

    var Chapters: [ChapterDTO]?
    /// Media source id, then thumbnail width, then the sheet layout.
    var Trickplay: [String: [String: TrickplayInfoDTO]]?
}

struct ChapterDTO: Decodable {
    var StartPositionTicks: Int64
    var Name: String?
}

struct TrickplayInfoDTO: Decodable {
    var Width: Int
    var Height: Int
    var TileWidth: Int
    var TileHeight: Int
    var ThumbnailCount: Int
    /// Milliseconds between thumbnails.
    var Interval: Int
}

struct PlaybackInfoResponseDTO: Decodable {
    var MediaSources: [MediaSourceDTO]?
    var PlaySessionId: String?
    var ErrorCode: String?
}

struct MediaSourceDTO: Decodable {
    var Id: String
    var Container: String?
    var Size: Int64?
    var RunTimeTicks: Int64?
    var DefaultAudioStreamIndex: Int?
    var DefaultSubtitleStreamIndex: Int?
    var MediaStreams: [MediaStreamDTO]?
}

struct MediaStreamDTO: Decodable {
    var Index: Int
    var `Type`: String
    var Codec: String?
    var Language: String?
    var Title: String?
    var DisplayTitle: String?
    var IsDefault: Bool?
    var IsForced: Bool?
    var IsExternal: Bool?
    var DeliveryUrl: String?
    var IsExternalUrl: Bool?
    var Channels: Int?
    var Width: Int?
    var Height: Int?
    var RealFrameRate: Double?
    var AverageFrameRate: Double?
    var BitDepth: Int?
    var BitRate: Int?
    var VideoRange: String?
    var VideoRangeType: String?
    var ColorTransfer: String?
    var DvProfile: Int?
}

struct MediaSegmentDTO: Decodable {
    var `Type`: String
    var StartTicks: Int64
    var EndTicks: Int64
}

struct PublicSystemInfoDTO: Decodable {
    var Id: String
    var ServerName: String?
    var Version: String?
    var ProductName: String?
}

struct AuthenticationResultDTO: Decodable {
    struct User: Decodable {
        var Id: String
        var Name: String
    }
    var AccessToken: String
    var ServerId: String?
    var User: User
}

struct QuickConnectResultDTO: Decodable {
    var Authenticated: Bool
    var Secret: String
    var Code: String
}

struct DiscoveryReplyDTO: Decodable {
    var Address: String
    var Id: String
    var Name: String?
}

// Request bodies.

struct AuthenticateByNameDTO: Encodable {
    var Username: String
    var Pw: String
}

struct QuickConnectSecretDTO: Encodable {
    var Secret: String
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

struct PlaybackReportDTO: Encodable {
    var ItemId: String
    var MediaSourceId: String
    var PlaySessionId: String?
    var PositionTicks: Int64
    var IsPaused: Bool?
    var PlayMethod: String?
    var CanSeek: Bool?
}
