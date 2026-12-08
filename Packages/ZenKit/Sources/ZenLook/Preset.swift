import Foundation
import ZenCore

public struct PresetID: StringID { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue } }

/// A named look: every built-in customisation option in one value. Saved
/// presets decode leniently, so data written by an older or newer version
/// still opens: a missing or unrecognised field takes its default.
public struct Preset: Identifiable, Hashable, Sendable {
    /// Written with every preset. Bump it when a field changes meaning, not when one is added.
    /// 2: Home gained the hero banner, which leads Home in presets saved before it.
    public static let version = 2

    public var id: PresetID
    public var name: String
    public var home = HomeLayout()
    public var grids = GridStyles()
    public var posterSize = PosterSize.medium
    public var showsTitles = true
    public var details = DetailsStyle.backdrop
    public var accent = Accent.magenta
    public var background = BackgroundMode.solid

    public init(id: PresetID, name: String) {
        self.id = id
        self.name = name
    }
}

extension Preset {
    public static let zen = Preset(id: "zen", name: "Zen")

    public static let cinema: Preset = {
        var preset = Preset(id: "cinema", name: "Cinema")
        preset.grids = GridStyles(movies: .landscape, shows: .landscape)
        preset.details = .poster
        preset.background = .focusedBackdrop
        return preset
    }()

    public static let compact: Preset = {
        var preset = Preset(id: "compact", name: "Compact")
        preset.posterSize = .small
        preset.grids = GridStyles(movies: .poster, shows: .list)
        preset.details = .minimal
        return preset
    }()

    public static let builtIns = [zen, cinema, compact]

    public var isBuiltIn: Bool { Self.builtIns.contains { $0.id == id } }
}

/// One row on Home, as a preset names it. Stored as a string such as `nextUp` or `library:<id>`.
public enum HomeRowID: Hashable, Sendable, RawRepresentable {
    /// The banner of trending titles across the top.
    case hero
    case continueWatching
    case nextUp
    case recentlyAdded
    case library(ItemID)

    /// The fixed rows ahead of the libraries, in the order a new preset shows them.
    public static let fixed: [HomeRowID] = [.hero, .continueWatching, .nextUp, .recentlyAdded]

    public init?(rawValue: String) {
        switch rawValue {
        case "hero": self = .hero
        case "continueWatching": self = .continueWatching
        case "nextUp": self = .nextUp
        case "recentlyAdded": self = .recentlyAdded
        default:
            guard rawValue.hasPrefix("library:"), rawValue.count > 8 else { return nil }
            self = .library(ItemID(rawValue: String(rawValue.dropFirst(8))))
        }
    }

    public var rawValue: String {
        switch self {
        case .hero: "hero"
        case .continueWatching: "continueWatching"
        case .nextUp: "nextUp"
        case .recentlyAdded: "recentlyAdded"
        case .library(let id): "library:\(id.rawValue)"
        }
    }
}

/// The order and visibility of Home's rows. Rows the preset has not placed
/// (a library added after it was saved) follow the placed ones in their standard order.
public struct HomeLayout: Hashable, Sendable {
    public var order: [HomeRowID] = []
    public var hidden: Set<HomeRowID> = []

    public init(order: [HomeRowID] = [], hidden: Set<HomeRowID> = []) {
        self.order = order
        self.hidden = hidden
    }

    /// Every available row, hidden ones included, in this layout's order.
    public func ordered(_ available: [HomeRowID]) -> [HomeRowID] {
        let present = Set(available)
        let placed = order.filter(present.contains)
        let placedSet = Set(placed)
        return placed + available.filter { !placedSet.contains($0) }
    }

    /// The rows Home shows, in order.
    public func visible(_ available: [HomeRowID]) -> [HomeRowID] {
        ordered(available).filter { !hidden.contains($0) }
    }

    /// Moves `row` one place up (negative) or down (positive) among `available`.
    public mutating func move(_ row: HomeRowID, by offset: Int, among available: [HomeRowID]) {
        var rows = ordered(available)
        guard let from = rows.firstIndex(of: row) else { return }
        let to = min(max(from + offset, 0), rows.count - 1)
        guard to != from else { return }
        rows.insert(rows.remove(at: from), at: to)
        // Rows that were placed but are not available now (a library offline) keep their place at the end.
        order = rows + order.filter { !rows.contains($0) }
    }

    public mutating func setHidden(_ row: HomeRowID, _ isHidden: Bool) {
        if isHidden { hidden.insert(row) } else { hidden.remove(row) }
    }
}

public enum GridStyle: String, Codable, Sendable, CaseIterable {
    case poster, landscape, list
}

/// A grid style for each kind of library, and per-library choices that override it.
public struct GridStyles: Hashable, Sendable {
    public var movies: GridStyle
    public var shows: GridStyle
    public var libraries: [ItemID: GridStyle]

    public init(movies: GridStyle = .poster, shows: GridStyle = .poster, libraries: [ItemID: GridStyle] = [:]) {
        self.movies = movies
        self.shows = shows
        self.libraries = libraries
    }

    public func style(for library: Library) -> GridStyle {
        libraries[library.id] ?? (library.kind == .movies ? movies : shows)
    }

    public mutating func set(_ style: GridStyle, for library: Library) {
        libraries[library.id] = style
    }
}

public enum PosterSize: String, Codable, Sendable, CaseIterable {
    case small, medium, large
}

public enum DetailsStyle: String, Codable, Sendable, CaseIterable {
    /// Full-bleed backdrop behind the text.
    case backdrop
    /// Poster on the left, text on the right, over a blurred backdrop.
    case poster
    /// No artwork behind the page: solid background, text and buttons.
    case minimal
}

public enum Accent: String, Codable, Sendable, CaseIterable {
    case magenta, blue, teal, green, amber, orange, red, white
}

public enum BackgroundMode: String, Codable, Sendable, CaseIterable {
    case solid
    case accentGradient
    /// Home shows the focused item's backdrop, blurred. Other screens stay solid.
    case focusedBackdrop
}

// MARK: Coding

extension Preset: Codable {
    private enum CodingKeys: String, CodingKey {
        case version = "v", id, name, home, grids, posterSize, showsTitles, details, accent, background
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(PresetID.self, forKey: .id)
        name = c.lenient(.name) ?? "Untitled"
        home = c.lenient(.home) ?? HomeLayout()
        // Rows a preset has not placed follow the placed ones, which would put the banner last.
        if (c.lenient(.version) ?? 1) < 2, !home.order.isEmpty, !home.order.contains(.hero) {
            home.order.insert(.hero, at: 0)
        }
        grids = c.lenient(.grids) ?? GridStyles()
        posterSize = c.lenient(.posterSize) ?? .medium
        showsTitles = c.lenient(.showsTitles) ?? true
        details = c.lenient(.details) ?? .backdrop
        accent = c.lenient(.accent) ?? .magenta
        background = c.lenient(.background) ?? .solid
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.version, forKey: .version)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(home, forKey: .home)
        try c.encode(grids, forKey: .grids)
        try c.encode(posterSize, forKey: .posterSize)
        try c.encode(showsTitles, forKey: .showsTitles)
        try c.encode(details, forKey: .details)
        try c.encode(accent, forKey: .accent)
        try c.encode(background, forKey: .background)
    }
}

extension HomeLayout: Codable {
    private enum CodingKeys: String, CodingKey { case order, hidden }

    /// Row names this version does not know are dropped rather than failing the preset.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        order = (c.lenient(.order) as [String]? ?? []).compactMap(HomeRowID.init(rawValue:))
        hidden = Set((c.lenient(.hidden) as [String]? ?? []).compactMap(HomeRowID.init(rawValue:)))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(order.map(\.rawValue), forKey: .order)
        try c.encode(hidden.map(\.rawValue).sorted(), forKey: .hidden)
    }
}

extension GridStyles: Codable {
    private enum CodingKeys: String, CodingKey { case movies, shows, libraries }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        movies = c.lenient(.movies) ?? .poster
        shows = c.lenient(.shows) ?? .poster
        let raw: [String: String] = c.lenient(.libraries) ?? [:]
        libraries = Dictionary(uniqueKeysWithValues: raw.compactMap { key, value in
            GridStyle(rawValue: value).map { (ItemID(rawValue: key), $0) }
        })
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(movies, forKey: .movies)
        try c.encode(shows, forKey: .shows)
        try c.encode(Dictionary(uniqueKeysWithValues: libraries.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: .libraries)
    }
}

extension KeyedDecodingContainer {
    /// The value at `key`, or nil when it is missing or does not decode (an
    /// unknown enum case from a newer version, a changed type).
    func lenient<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}
