import Foundation
import ZenCore

/// One playable stream an addon returned: always an http(s) link.
public struct AddonStream: Hashable, Sendable {
    public var addonID: String
    public var addonName: String
    public var url: URL
    /// Short label, usually provider plus quality; may contain line breaks.
    public var name: String?
    /// The deprecated older name for `description`; many addons (Torrentio) still send only this.
    public var title: String?
    public var description: String?
    public var filename: String?
    /// Bytes.
    public var videoSize: Int64?
    /// Pick the stream with the same group for the next episode.
    public var bingeGroup: String?
    /// From `behaviorHints.proxyHeaders.request`: send these when opening `url`.
    public var requestHeaders: [String: String]
    /// The URL is not a browser-ready MP4. mpv plays it anyway, so this is a hint only.
    public var notWebReady: Bool

    public init(
        addonID: String, addonName: String, url: URL, name: String? = nil, title: String? = nil,
        description: String? = nil, filename: String? = nil, videoSize: Int64? = nil, bingeGroup: String? = nil,
        requestHeaders: [String: String] = [:], notWebReady: Bool = false
    ) {
        self.addonID = addonID; self.addonName = addonName; self.url = url; self.name = name; self.title = title
        self.description = description; self.filename = filename; self.videoSize = videoSize
        self.bingeGroup = bingeGroup; self.requestHeaders = requestHeaders; self.notWebReady = notWebReady
    }

    /// The long text to show under the name.
    public var details: String? { description ?? title }

    public var quality: StreamQuality {
        StreamQuality(parsing: [name, details, filename].compactMap { $0 }.joined(separator: "\n"), size: videoSize)
    }

    /// What the player opens. `title` is the movie or episode name the app shows.
    public func playbackSource(for content: ContentID, title: String, startPosition: TimeInterval = 0) -> PlaybackSource {
        let ext = filename.map { ($0 as NSString).pathExtension.lowercased() }
        return PlaybackSource(
            url: url,
            headers: requestHeaders,
            origin: .addon(addonID: addonID, contentID: content.stremioID),
            title: title,
            seriesID: content.seriesID,
            container: ext?.isEmpty == false ? ext : nil,
            startPosition: startPosition,
            fileSize: videoSize
        )
    }
}

// MARK: - Wire format

/// `{ "streams": [Stream] }`. A malformed entry is dropped, not the whole list.
struct StreamResponse: Decodable {
    var streams: [Lossy<WireStream>]

    func playable(from addon: InstalledAddon) -> [AddonStream] {
        streams.compactMap { $0.value?.addonStream(from: addon) }
    }
}

struct Lossy<T: Decodable>: Decodable {
    var value: T?
    init(from decoder: any Decoder) throws { value = try? T(from: decoder) }
}

/// Every field optional and decoded leniently: addons add keys of their own and get types wrong.
struct WireStream: Decodable {
    var url: String?
    var name: String?
    var title: String?
    var description: String?
    var behaviorHints: Hints?

    struct Hints: Decodable {
        var filename: String?
        var videoSize: Int64?
        var bingeGroup: String?
        var notWebReady: Bool?
        var requestHeaders: [String: String]?

        private enum CodingKeys: String, CodingKey { case filename, videoSize, bingeGroup, notWebReady, proxyHeaders }
        private struct ProxyHeaders: Decodable { var request: [String: String]? }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            filename = try? c.decodeIfPresent(String.self, forKey: .filename)
            videoSize = (try? c.decodeIfPresent(Int64.self, forKey: .videoSize))
                ?? (try? c.decodeIfPresent(Double.self, forKey: .videoSize)).flatMap { Int64(exactly: $0.rounded()) }
            bingeGroup = try? c.decodeIfPresent(String.self, forKey: .bingeGroup)
            notWebReady = try? c.decodeIfPresent(Bool.self, forKey: .notWebReady)
            requestHeaders = (try? c.decodeIfPresent(ProxyHeaders.self, forKey: .proxyHeaders))?.request
        }
    }

    private enum CodingKeys: String, CodingKey { case url, name, title, description, behaviorHints }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        behaviorHints = try? c.decodeIfPresent(Hints.self, forKey: .behaviorHints)
    }

    /// The keep rule: a stream is playable iff it has a `url` with an http(s) scheme.
    /// Torrents (`infoHash`), YouTube (`ytId`), browser links (`externalUrl`) and the rest have none.
    func addonStream(from addon: InstalledAddon) -> AddonStream? {
        guard let url = url.flatMap(URL.init(string:)), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
        return AddonStream(
            addonID: addon.id, addonName: addon.name, url: url, name: name, title: title, description: description,
            filename: behaviorHints?.filename, videoSize: behaviorHints?.videoSize, bingeGroup: behaviorHints?.bingeGroup,
            requestHeaders: behaviorHints?.requestHeaders ?? [:], notWebReady: behaviorHints?.notWebReady ?? false
        )
    }
}
