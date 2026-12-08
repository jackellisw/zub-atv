import Foundation

/// The parts of an addon's `manifest.json` the app uses. Catalogs, config forms and
/// other fields are dropped at decode, so a stored manifest stays small.
public struct AddonManifest: Hashable, Codable, Sendable {
    public var id: String
    public var version: String
    public var name: String
    public var description: String?
    public var logo: String?
    public var types: [String]
    /// Absent means the addon accepts every id.
    public var idPrefixes: [String]?
    public var resources: [Resource]
    public var configurationRequired: Bool

    /// A string resource in the manifest inherits the manifest's `types` and `idPrefixes`;
    /// an object resource can carry its own.
    public struct Resource: Hashable, Codable, Sendable {
        public var name: String
        public var types: [String]?
        public var idPrefixes: [String]?

        public init(name: String, types: [String]? = nil, idPrefixes: [String]? = nil) {
            self.name = name; self.types = types; self.idPrefixes = idPrefixes
        }

        public init(from decoder: any Decoder) throws {
            if let name = try? decoder.singleValueContainer().decode(String.self) {
                self.init(name: name)
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                name: try container.decode(String.self, forKey: .name),
                types: try? container.decodeIfPresent([String].self, forKey: .types),
                idPrefixes: try? container.decodeIfPresent([String].self, forKey: .idPrefixes)
            )
        }
    }

    public init(
        id: String, version: String, name: String, description: String? = nil, logo: String? = nil,
        types: [String], idPrefixes: [String]? = nil, resources: [Resource], configurationRequired: Bool = false
    ) {
        self.id = id; self.version = version; self.name = name; self.description = description; self.logo = logo
        self.types = types; self.idPrefixes = idPrefixes; self.resources = resources
        self.configurationRequired = configurationRequired
    }

    private enum CodingKeys: String, CodingKey {
        case id, version, name, description, logo, types, idPrefixes, resources, behaviorHints, configurationRequired
    }

    private struct BehaviorHints: Decodable { var configurationRequired: Bool? }

    /// Reads both the wire manifest (flag under `behaviorHints`) and the stored form (flag at top level).
    /// Optional fields decode leniently: addons add their own keys and get types wrong.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        version = (try? c.decode(String.self, forKey: .version)) ?? ""
        name = try c.decode(String.self, forKey: .name)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        logo = try? c.decodeIfPresent(String.self, forKey: .logo)
        types = (try? c.decodeIfPresent([String].self, forKey: .types)) ?? []
        idPrefixes = try? c.decodeIfPresent([String].self, forKey: .idPrefixes)
        resources = try c.decode([Resource].self, forKey: .resources)
        configurationRequired = (try? c.decodeIfPresent(Bool.self, forKey: .configurationRequired))
            ?? (try? c.decodeIfPresent(BehaviorHints.self, forKey: .behaviorHints))?.configurationRequired
            ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(version, forKey: .version)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(description, forKey: .description)
        try c.encodeIfPresent(logo, forKey: .logo)
        try c.encode(types, forKey: .types)
        try c.encodeIfPresent(idPrefixes, forKey: .idPrefixes)
        try c.encode(resources, forKey: .resources)
        if configurationRequired { try c.encode(true, forKey: .configurationRequired) }
    }

    /// Whether to ask this addon for streams of `content`, per the SDK's manifest rules.
    public func servesStreams(for content: ContentID) -> Bool {
        resources.contains { resource in
            guard resource.name == "stream", (resource.types ?? types).contains(content.type.rawValue) else { return false }
            guard let prefixes = resource.idPrefixes ?? idPrefixes else { return true }
            return prefixes.contains { content.stremioID.hasPrefix($0) }
        }
    }

    /// Offers streams for movies or shows, so it can play something here.
    var offersMovieOrSeriesStreams: Bool {
        resources.contains { resource in
            resource.name == "stream" && (resource.types ?? types).contains { $0 == "movie" || $0 == "series" }
        }
    }
}

/// An addon the user installed. `manifestURL` can hold a debrid key in its path,
/// so never log it or put it in an error.
public struct InstalledAddon: Identifiable, Hashable, Codable, Sendable {
    /// The normalized transport URL: http(s), ending in `/manifest.json`, any config
    /// path segments and query kept as pasted.
    public var manifestURL: URL
    public var manifest: AddonManifest

    public init(manifestURL: URL, manifest: AddonManifest) {
        self.manifestURL = manifestURL; self.manifest = manifest
    }

    public var id: String { manifest.id }
    public var name: String { manifest.name }

    /// Turns a pasted link into the transport URL: `stremio://` becomes `https://`, a bare
    /// host gets `https://`, a missing `/manifest.json` (or a `/configure` page link) is
    /// fixed, and everything else is kept, since addons keep their config in the path.
    public static func manifestURL(fromLink link: String) -> URL? {
        var text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if let separator = text.range(of: "://") {
            let scheme = text[..<separator.lowerBound].lowercased()
            let rest = text[separator.upperBound...]
            switch scheme {
            case "stremio", "https": text = "https://" + rest
            case "http": text = "http://" + rest
            default: return nil
            }
        } else if text.contains(/^[A-Za-z][A-Za-z0-9+.-]*:(?![0-9])/) {
            return nil // another scheme without slashes, such as `magnet:`
        } else {
            text = "https://" + text
        }
        guard var components = URLComponents(string: text), components.host?.isEmpty == false else { return nil }
        components.fragment = nil
        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/configure") { path.removeLast("/configure".count) }
        if !path.hasSuffix("/manifest.json") { path += "/manifest.json" }
        components.percentEncodedPath = path
        return components.url
    }

    /// `{base}/stream/{type}/{id}.json`, built the way stremio-core builds it: replace the
    /// trailing `/manifest.json`, keep everything before it and the query after it.
    func streamURL(for content: ContentID) -> URL {
        var components = URLComponents(url: manifestURL, resolvingAgainstBaseURL: false)!
        let base = components.percentEncodedPath.dropLast("/manifest.json".count)
        components.percentEncodedPath = "\(base)/stream/\(content.type.rawValue)/\(content.pathSegment).json"
        return components.url!
    }
}

extension Array where Element == InstalledAddon {
    /// Installing an addon that is already present (same manifest id) replaces it in
    /// place, so reinstalling with a new config link keeps the user's order.
    public mutating func install(_ addon: InstalledAddon) {
        if let index = firstIndex(where: { $0.id == addon.id }) {
            self[index] = addon
        } else {
            append(addon)
        }
    }

    /// Moves an addon up (negative `offset`) or down the list, which is the order Play and
    /// Sources take streams in. Past either end it stops there.
    public mutating func move(_ id: InstalledAddon.ID, by offset: Int) {
        guard let index = firstIndex(where: { $0.id == id }) else { return }
        insert(remove(at: index), at: Swift.min(Swift.max(index + offset, 0), count))
    }
}

/// Why an addon link could not be installed. `errorDescription` is plain words for the TV.
public enum AddonError: Error, Hashable, Sendable, LocalizedError {
    case invalidLink
    case unreachable
    case http(status: Int)
    case notAnAddon
    case noStreams(addonName: String)
    case needsConfiguration(addonName: String)

    public var errorDescription: String? {
        switch self {
        case .invalidLink:
            "That doesn't look like an addon link. Paste the link that ends in manifest.json."
        case .unreachable:
            "Couldn't reach the addon. Check the link and your internet connection."
        case .http(let status):
            "The addon answered with error \(status). Check the link, or try again later."
        case .notAnAddon:
            "That link didn't return a Stremio addon."
        case .noStreams(let name):
            "\(name) doesn't offer streams for movies or shows, so it can't play anything here."
        case .needsConfiguration(let name):
            "\(name) needs setting up first. Open its configure page, then paste the link it gives you."
        }
    }
}
