import Foundation
import ZenCore

public struct PresetID: StringID { public let rawValue: String; public init(rawValue: String) { self.rawValue = rawValue } }

/// A named look: every built-in customisation option in one value, from how the app is
/// navigated down to the colour of a progress bar. Saved presets decode leniently, so data
/// written by an older or newer version still opens: a missing or unrecognised field takes
/// its default, and every default is how the app looked before that option existed.
public struct Preset: Identifiable, Hashable, Sendable {
    /// Written with every preset. Bump it when a field changes meaning, not when one is added.
    /// 2: Home gained the hero banner, which leads Home in presets saved before it.
    /// 3: `captions` replaced `showsTitles`; looks gained navigation, hero, card, focus,
    ///    corner, palette, row-title and spacing options.
    public static let version = 3

    public var id: PresetID
    public var name: String

    // Layout
    public var navigation = Navigation.tabBar
    public var hero = HeroStyle.banner
    public var home = HomeLayout()
    public var grids = GridStyles()
    public var details = DetailsStyle.backdrop

    // Cards
    public var cards = CardStyles()
    public var posterSize = PosterSize.medium
    public var captions = Captions.under
    public var focus = FocusEffect.lift
    public var corners = Corners.rounded

    // Colour
    public var palette = Palette.graphite
    public var accent = Accent.magenta
    public var background = BackgroundMode.solid

    // Type and spacing
    public var rowTitles = RowTitleStyle.quiet
    public var spacing = Spacing.standard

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

    /// Black, red, a side menu, a billboard with Play, small landscape cards named inside the
    /// artwork, Top 10 numbers on ranked rows, and a border that grows round the focused card.
    public static let netflixStyle: Preset = {
        var preset = Preset(id: "netflix-style", name: "Netflix Style")
        preset.navigation = .sideMenu
        preset.hero = .billboard
        preset.grids = GridStyles(movies: .landscape, shows: .landscape)
        preset.cards = CardStyles(titles: .landscape, resume: .landscape, numbersRanked: true)
        preset.posterSize = .small
        preset.captions = .inside
        preset.focus = .border
        preset.corners = .square
        preset.palette = .black
        preset.accent = .crimson
        preset.rowTitles = .bold
        preset.spacing = .tight
        return preset
    }()

    /// The tvOS TV app: top tabs, a full-bleed banner, landscape rows with a larger Up Next,
    /// white focus, the system lift, round corners and room between everything.
    public static let appleTVStyle: Preset = {
        var preset = Preset(id: "appletv-style", name: "Apple TV Style")
        preset.cards = CardStyles(titles: .landscape, resume: .wide)
        preset.corners = .round
        preset.palette = .black
        preset.accent = .white
        preset.rowTitles = .large
        preset.spacing = .roomy
        return preset
    }()

    /// A navy-to-purple wash, a side menu, the banner, landscape cards with an outline on focus,
    /// and a deep blue accent.
    public static let maxStyle: Preset = {
        var preset = Preset(id: "max-style", name: "Max Style")
        preset.navigation = .sideMenu
        preset.grids = GridStyles(movies: .landscape, shows: .landscape)
        preset.cards = CardStyles(titles: .landscape, resume: .landscape)
        preset.focus = .outline
        preset.palette = .midnight
        preset.accent = .cobalt
        preset.rowTitles = .bold
        return preset
    }()

    /// Dark blue with a bright blue accent, top tabs, a billboard, wide cards and square corners.
    public static let paramountStyle: Preset = {
        var preset = Preset(id: "paramount-style", name: "Paramount+ Style")
        preset.hero = .billboard
        preset.grids = GridStyles(movies: .landscape, shows: .landscape)
        preset.cards = CardStyles(titles: .wide, resume: .wide)
        preset.posterSize = .small
        preset.focus = .border
        preset.corners = .square
        preset.palette = .navy
        preset.accent = .blue
        preset.rowTitles = .bold
        preset.spacing = .tight
        return preset
    }()

    public static let builtIns = [zen, cinema, compact, netflixStyle, appleTVStyle, maxStyle, paramountStyle]

    public var isBuiltIn: Bool { Self.builtIns.contains { $0.id == id } }
}

// MARK: Layout

/// How the app's sections (Home, Discover, each library, Search, Settings) are reached.
public enum Navigation: String, Codable, Sendable, CaseIterable {
    /// tvOS's tab bar across the top.
    case tabBar
    /// A menu down the left edge. Back from a page opens it; moving right into the page closes it.
    case sideMenu
}

/// How Home's banner of trending titles presents them.
public enum HeroStyle: String, Codable, Sendable, CaseIterable {
    /// A full-bleed backdrop with the title, overview, More Info and page dots. Left and right
    /// on More Info move between titles.
    case banner
    /// Taller, with a larger title, Play for titles the server has, and More Info. Left and right
    /// move between the buttons.
    case billboard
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

public enum DetailsStyle: String, Codable, Sendable, CaseIterable {
    /// Full-bleed backdrop behind the text.
    case backdrop
    /// Poster on the left, text on the right, over a blurred backdrop.
    case poster
    /// No artwork behind the page: solid background, text and buttons.
    case minimal
}

// MARK: Cards

/// What a row of cards holds, which decides the cards it gets.
public enum RowKind: Sendable {
    /// Movies and shows to open: Recently Added, a library's newest, TMDB lists, More Like This.
    case titles
    /// Things to carry on with, which play on Select: Continue Watching and Next Up.
    case resume
    /// A list in rank order: Trending.
    case ranked
}

/// The artwork a card shows and its proportions.
public enum CardShape: String, Codable, Sendable, CaseIterable {
    /// 2:3 poster.
    case poster
    /// 16:9 backdrop or still.
    case landscape
    /// 2:1 backdrop, larger than a landscape card.
    case wide
}

/// The card shape for each kind of row.
public struct CardStyles: Hashable, Sendable {
    public var titles: CardShape
    public var resume: CardShape
    /// Ranked rows show their first ten as posters beside large numbers, instead of as title cards.
    public var numbersRanked: Bool

    public init(titles: CardShape = .poster, resume: CardShape = .landscape, numbersRanked: Bool = false) {
        self.titles = titles
        self.resume = resume
        self.numbersRanked = numbersRanked
    }

    public func shape(for kind: RowKind) -> CardShape {
        switch kind {
        case .titles: titles
        case .resume: resume
        case .ranked: numbersRanked ? .poster : titles
        }
    }
}

/// How wide cards are. The name is older than the other card shapes; it sizes them all.
public enum PosterSize: String, Codable, Sendable, CaseIterable {
    case small, medium, large
}

/// Where a card names its title.
public enum Captions: String, Codable, Sendable, CaseIterable {
    /// Under the artwork.
    case under
    /// Over the foot of the artwork, on a dark fade.
    case inside
    /// Not at all. Continue Watching and Next Up still caption their cards, under the artwork.
    case hidden
}

/// What happens to a card when it takes focus.
public enum FocusEffect: String, Codable, Sendable, CaseIterable {
    /// tvOS's own: the artwork lifts, casts a shadow and tilts with the remote.
    case lift
    /// The card grows and a bright border appears round the artwork.
    case border
    /// A ring appears round the artwork, a little away from it; the card keeps its size.
    case outline
}

public enum Corners: String, Codable, Sendable, CaseIterable {
    case square, rounded, round
}

// MARK: Colour

/// The colours behind and on every screen: background, surfaces and text. The accent is separate.
public enum Palette: String, Codable, Sendable, CaseIterable {
    /// Near-black with a cool tint.
    case graphite
    /// Pure black.
    case black
    /// Navy into purple, corner to corner.
    case midnight
    /// Dark blue.
    case navy
}

public enum Accent: String, Codable, Sendable, CaseIterable {
    case magenta, blue, cobalt, teal, green, amber, orange, red, crimson, white
}

public enum BackgroundMode: String, Codable, Sendable, CaseIterable {
    /// The palette's background.
    case solid
    /// A wash of the accent over the palette's background.
    case accentGradient
    /// Home shows the focused item's backdrop, blurred. Other screens stay solid.
    case focusedBackdrop
}

// MARK: Type and spacing

/// How the titles over rows of cards read.
public enum RowTitleStyle: String, Codable, Sendable, CaseIterable {
    /// Semibold, in the secondary text colour.
    case quiet
    /// Bold, in the primary text colour.
    case bold
    /// Larger and semibold, in the primary text colour.
    case large
}

/// Room between cards and between rows.
public enum Spacing: String, Codable, Sendable, CaseIterable {
    case tight, standard, roomy
}

// MARK: Coding

extension Preset: Codable {
    private enum CodingKeys: String, CodingKey {
        case version = "v", id, name, navigation, hero, home, grids, details
        case cards, posterSize, captions, focus, corners, palette, accent, background, rowTitles, spacing
        /// Version 2 and earlier: true for `captions` under, false for hidden.
        case showsTitles
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(PresetID.self, forKey: .id)
        name = c.lenient(.name) ?? "Untitled"
        navigation = c.lenient(.navigation) ?? .tabBar
        hero = c.lenient(.hero) ?? .banner
        home = c.lenient(.home) ?? HomeLayout()
        // Rows a preset has not placed follow the placed ones, which would put the banner last.
        if (c.lenient(.version) ?? 1) < 2, !home.order.isEmpty, !home.order.contains(.hero) {
            home.order.insert(.hero, at: 0)
        }
        grids = c.lenient(.grids) ?? GridStyles()
        details = c.lenient(.details) ?? .backdrop
        cards = c.lenient(.cards) ?? CardStyles()
        posterSize = c.lenient(.posterSize) ?? .medium
        captions = c.lenient(.captions) ?? (c.lenient(.showsTitles) == false ? .hidden : .under)
        focus = c.lenient(.focus) ?? .lift
        corners = c.lenient(.corners) ?? .rounded
        palette = c.lenient(.palette) ?? .graphite
        accent = c.lenient(.accent) ?? .magenta
        background = c.lenient(.background) ?? .solid
        rowTitles = c.lenient(.rowTitles) ?? .quiet
        spacing = c.lenient(.spacing) ?? .standard
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.version, forKey: .version)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(navigation, forKey: .navigation)
        try c.encode(hero, forKey: .hero)
        try c.encode(home, forKey: .home)
        try c.encode(grids, forKey: .grids)
        try c.encode(details, forKey: .details)
        try c.encode(cards, forKey: .cards)
        try c.encode(posterSize, forKey: .posterSize)
        try c.encode(captions, forKey: .captions)
        try c.encode(focus, forKey: .focus)
        try c.encode(corners, forKey: .corners)
        try c.encode(palette, forKey: .palette)
        try c.encode(accent, forKey: .accent)
        try c.encode(background, forKey: .background)
        try c.encode(rowTitles, forKey: .rowTitles)
        try c.encode(spacing, forKey: .spacing)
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

extension CardStyles: Codable {
    private enum CodingKeys: String, CodingKey { case titles, resume, numbersRanked }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        titles = c.lenient(.titles) ?? .poster
        resume = c.lenient(.resume) ?? .landscape
        numbersRanked = c.lenient(.numbersRanked) ?? false
    }
}

extension KeyedDecodingContainer {
    /// The value at `key`, or nil when it is missing or does not decode (an
    /// unknown enum case from a newer version, a changed type).
    func lenient<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}
