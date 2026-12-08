import Foundation
import ZenCore

/// The Stremio content type an addon is asked for. Episodes are asked for as `series`.
public enum ContentType: String, Codable, Sendable {
    case movie, series
}

/// A title addons can supply streams for, keyed by IMDb id the way Stremio addons expect.
public enum ContentID: Hashable, Sendable {
    case movie(imdb: String)
    case episode(imdb: String, season: Int, episode: Int)

    public var type: ContentType {
        switch self {
        case .movie: .movie
        case .episode: .series
        }
    }

    /// The show's IMDb id for an episode, which keys per-show choices like remembered subtitles.
    var seriesID: ItemID? {
        guard case .episode(let imdb, _, _) = self else { return nil }
        return ItemID(rawValue: imdb)
    }

    /// `tt0133093` for a movie, `tt0898266:9:17` for an episode (no zero padding).
    public var stremioID: String {
        switch self {
        case .movie(let imdb): imdb
        case .episode(let imdb, let season, let episode): "\(imdb):\(season):\(episode)"
        }
    }

    public init?(stremioID: String) {
        let parts = stremioID.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch parts.count {
        case 1 where !parts[0].isEmpty:
            self = .movie(imdb: parts[0])
        case 3 where !parts[0].isEmpty:
            guard let season = Int(parts[1]), let episode = Int(parts[2]) else { return nil }
            self = .episode(imdb: parts[0], season: season, episode: episode)
        default:
            return nil
        }
    }

    /// The id as one path segment, encoded like `encodeURIComponent` (stremio-core and Nuvio
    /// do the same), so the colon goes out as `%3A`.
    var pathSegment: String {
        stremioID.addingPercentEncoding(withAllowedCharacters: Self.uriComponentSafe) ?? stremioID
    }

    private static let uriComponentSafe = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()"
    )
}

/// Stored as the Stremio id string, which keeps the progress store small and lets it key a JSON object.
extension ContentID: Codable, CodingKeyRepresentable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let id = ContentID(stremioID: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a Stremio id: \(text)")
        }
        self = id
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(stremioID)
    }

    public var codingKey: any CodingKey { Key(stringValue: stremioID) }

    public init?<T: CodingKey>(codingKey: T) {
        self.init(stremioID: codingKey.stringValue)
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}
