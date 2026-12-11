import Foundation
import Testing
import ZenCore
@testable import ZenLook

private func decode(_ json: String) throws -> Preset {
    try JSONDecoder().decode(Preset.self, from: Data(json.utf8))
}

// MARK: Decoding

@Test func presetFromAnOlderVersionTakesDefaultsForMissingFields() throws {
    let preset = try decode(#"{"v": 1, "id": "p1", "name": "Mine", "accent": "teal"}"#)
    #expect(preset.name == "Mine")
    #expect(preset.accent == .teal)
    #expect(preset.posterSize == .medium)
    #expect(preset.captions == .under)
    #expect(preset.details == .backdrop)
    #expect(preset.background == .solid)
    #expect(preset.grids == GridStyles())
    #expect(preset.home == HomeLayout())
}

/// A preset as version 2 wrote it: every field it had, none of version 3's.
private let savedByVersion2 = """
{"v":2,"id":"p1","name":"Old","home":{"order":[],"hidden":["nextUp"]},
 "grids":{"movies":"landscape","shows":"poster","libraries":{}},
 "posterSize":"large","showsTitles":false,"details":"poster","accent":"amber","background":"accentGradient"}
"""

@Test func aVersion2PresetLooksAsItDidBefore() throws {
    let preset = try decode(savedByVersion2)
    var expected = Preset(id: "p1", name: "Old")
    expected.home = HomeLayout(hidden: [.nextUp])
    expected.grids = GridStyles(movies: .landscape, shows: .poster)
    expected.posterSize = .large
    expected.captions = .hidden
    expected.details = .poster
    expected.accent = .amber
    expected.background = .accentGradient
    #expect(preset == expected)
    // Every option version 3 added takes the value that draws the app as version 2 did.
    #expect(preset.hero == .banner)
    #expect(preset.cards == CardStyles())
    #expect(preset.focus == .lift)
    #expect(preset.corners == .rounded)
    #expect(preset.palette == .graphite)
    #expect(preset.rowTitles == .quiet)
    #expect(preset.spacing == .standard)
}

@Test func titlesUnderPostersBecomeCaptionsUnder() throws {
    #expect(try decode(#"{"v": 2, "id": "p1", "showsTitles": true}"#).captions == .under)
    #expect(try decode(#"{"v": 2, "id": "p1", "showsTitles": false}"#).captions == .hidden)
    #expect(try decode(#"{"v": 2, "id": "p1"}"#).captions == .under)
    // A version 3 preset says where captions go; a stray old flag does not override it.
    #expect(try decode(#"{"v": 3, "id": "p1", "captions": "inside", "showsTitles": false}"#).captions == .inside)
}

@Test func presetFromANewerVersionIgnoresWhatItDoesNotKnow() throws {
    let preset = try decode("""
    {"v": 7, "id": "p1", "name": "Future", "posterSize": "huge", "details": "poster", "sparkles": true,
     "grids": {"movies": "carousel", "shows": "list", "libraries": {"lib1": "list", "lib2": "wall"}},
     "home": {"order": ["discover", "library:lib1", "nextUp"], "hidden": ["nextUp", "trending"]},
     "navigation": "floating", "hero": "billboard", "palette": "sepia", "focus": "glow",
     "cards": {"titles": "square", "resume": "wide", "numbersRanked": "yes"}, "captions": "beside",
     "corners": "round", "rowTitles": "caps", "spacing": "roomy", "accent": "gold"}
    """)
    #expect(preset.posterSize == .medium, "an unknown size falls back to the default")
    #expect(preset.details == .poster)
    #expect(preset.grids.movies == .poster)
    #expect(preset.grids.shows == .list)
    #expect(preset.grids.libraries == ["lib1": .list])
    #expect(preset.home.order == [.library("lib1"), .nextUp])
    #expect(preset.home.hidden == [.nextUp])
    #expect(preset.hero == .billboard)
    #expect(preset.palette == .graphite)
    #expect(preset.focus == .lift)
    #expect(preset.cards == CardStyles())
    #expect(preset.captions == .under)
    #expect(preset.corners == .round)
    #expect(preset.rowTitles == .quiet)
    #expect(preset.spacing == .roomy)
    #expect(preset.accent == .white)
}

@Test func theOldDefaultAccentOpensAsWhite() throws {
    #expect(try decode(#"{"v": 4, "id": "p1", "accent": "glacier"}"#).accent == .white)
    #expect(try decode(#"{"v": 4, "id": "p1", "accent": "crimson"}"#).accent == .crimson)
    #expect(try decode(#"{"v": 4, "id": "p1"}"#).accent == .white)
    // Picked since version 5, glacier stays.
    #expect(try decode(#"{"v": 5, "id": "p1", "accent": "glacier"}"#).accent == .glacier)
}

@Test func aVersion3PresetKeepsItsNumbersAndDropsItsCardShapes() throws {
    let preset = try decode(#"{"v": 3, "id": "p1", "cards": {"titles": "wide", "resume": "poster", "numbersRanked": true}}"#)
    #expect(preset.cards == CardStyles(numbersRanked: true))
    let json = String(decoding: try JSONEncoder().encode(preset), as: UTF8.self)
    #expect(!json.contains("titles") && !json.contains("resume"), "written back without the old shapes: \(json)")
    #expect(try decode(#"{"v": 3, "id": "p1", "cards": {}}"#).cards == CardStyles())
}

@Test func rowsTakeTheirShapeWhateverTheLook() {
    #expect(RowKind.resume.shape == .landscape, "Continue Watching and Next Up are stills")
    #expect(RowKind.titles.shape == .poster)
    #expect(RowKind.ranked.shape == .poster)
}

@Test func presetRoundTrips() throws {
    var preset = Preset.compact
    preset.id = "p2"
    preset.name = "Round Trip"
    preset.accent = .amber
    preset.home = HomeLayout(order: [.library("lib1"), .continueWatching], hidden: [.nextUp])
    preset.grids.libraries["lib9"] = .landscape
    preset.hero = .billboard
    preset.cards = CardStyles(numbersRanked: true)
    preset.captions = .inside
    preset.focus = .outline
    preset.corners = .square
    preset.palette = .midnight
    preset.rowTitles = .large
    preset.spacing = .tight
    let data = try JSONEncoder().encode(preset)
    let decoded = try JSONDecoder().decode(Preset.self, from: data)
    #expect(decoded == preset)
    let json = String(decoding: data, as: UTF8.self)
    #expect(json.contains(#""v":5"#))
    #expect(!json.contains("showsTitles"))
}

@Test func presetWithoutAnIDDoesNotDecode() {
    #expect(throws: DecodingError.self) { try decode(#"{"name": "Nameless"}"#) }
}

@Test func everyBuiltInRoundTrips() throws {
    for preset in Preset.builtIns {
        #expect(try JSONDecoder().decode(Preset.self, from: JSONEncoder().encode(preset)) == preset)
    }
}

// MARK: Built-ins

@Test func builtInsMatchTheirDescriptions() {
    let movies = Library(id: "m", name: "Movies", kind: .movies)
    let shows = Library(id: "s", name: "Shows", kind: .shows)
    #expect(Preset.zen == Preset(id: "zen", name: "Zen"), "Zen is the defaults")
    #expect(Preset.zen.grids.style(for: movies) == .poster)
    #expect(Preset.cinema.grids.style(for: movies) == .landscape)
    #expect(Preset.cinema.details == .poster)
    #expect(Preset.cinema.background == .focusedBackdrop)
    #expect(Preset.compact.posterSize == .small)
    #expect(Preset.compact.grids.style(for: shows) == .list)
    #expect(Preset.compact.grids.style(for: movies) == .poster)
    #expect(Preset.compact.details == .minimal)
    #expect(Preset.builtIns.allSatisfy { $0.isBuiltIn })
}

@Test func zenIsNotPurple() {
    #expect(Preset.zen.accent == .white)
    #expect(Preset.zen.palette == .graphite)
}

@Test func everyBuiltInSpacesItsCardsAlike() {
    #expect(Preset.builtIns.allSatisfy { $0.spacing == .standard })
}

@Test func netflixStyle() {
    let look = Preset.netflixStyle
    #expect(look.name == "Netflix Style")
    #expect(look.hero == .billboard)
    #expect(look.cards == CardStyles(numbersRanked: true))
    #expect(look.posterSize == .small)
    #expect(look.captions == .inside)
    #expect(look.focus == .border)
    #expect(look.corners == .square)
    #expect(look.palette == .black)
    #expect(look.accent == .crimson)
    #expect(look.background == .solid)
    #expect(look.rowTitles == .bold)
    #expect(look.grids == GridStyles(movies: .landscape, shows: .landscape))
    #expect(look.details == .backdrop)
}

@Test func appleTVStyle() {
    let look = Preset.appleTVStyle
    #expect(look.name == "Apple TV Style")
    #expect(look.hero == .banner)
    #expect(look.cards == CardStyles())
    #expect(look.posterSize == .medium)
    #expect(look.captions == .under)
    #expect(look.focus == .lift)
    #expect(look.corners == .round)
    #expect(look.palette == .black)
    #expect(look.accent == .white)
    #expect(look.rowTitles == .large)
    #expect(look.grids == GridStyles())
}

@Test func maxStyle() {
    let look = Preset.maxStyle
    #expect(look.name == "Max Style")
    #expect(look.hero == .banner)
    #expect(look.cards == CardStyles())
    #expect(look.captions == .under)
    #expect(look.focus == .outline)
    #expect(look.corners == .rounded)
    #expect(look.palette == .midnight)
    #expect(look.accent == .cobalt)
    #expect(look.rowTitles == .bold)
    #expect(look.grids == GridStyles(movies: .landscape, shows: .landscape))
}

@Test func paramountStyle() {
    let look = Preset.paramountStyle
    #expect(look.name == "Paramount+ Style")
    #expect(look.hero == .billboard)
    #expect(look.cards == CardStyles())
    #expect(look.posterSize == .small)
    #expect(look.captions == .under)
    #expect(look.focus == .border)
    #expect(look.corners == .square)
    #expect(look.palette == .navy)
    #expect(look.accent == .blue)
    #expect(look.rowTitles == .bold)
    #expect(look.grids == GridStyles(movies: .landscape, shows: .landscape))
}

@Test func builtInsHaveTheirOwnIDsNamesAndLooks() {
    let all = Preset.builtIns
    #expect(Set(all.map(\.id)).count == all.count)
    #expect(Set(all.map(\.name)).count == all.count)
    // No built-in is another under a new name.
    let looks = all.map { preset in
        var look = preset
        look.id = "same"
        look.name = "Same"
        return look
    }
    #expect(Set(looks).count == all.count)
}

@Test func aLibraryChoiceOverridesItsKind() {
    var grids = GridStyles(movies: .landscape, shows: .poster)
    let kids = Library(id: "k", name: "Kids", kind: .movies)
    grids.set(.list, for: kids)
    #expect(grids.style(for: kids) == .list)
    #expect(grids.style(for: Library(id: "m", name: "Movies", kind: .movies)) == .landscape)
}

// MARK: Home rows

private let standard: [HomeRowID] = HomeRowID.fixed + [.library("movies"), .library("shows")]

@Test func aNewLayoutShowsTheStandardRows() {
    #expect(HomeLayout().visible(standard) == standard)
}

@Test func hiddenRowsDropOutAndPlacedRowsLead() {
    let layout = HomeLayout(order: [.library("shows"), .nextUp], hidden: [.continueWatching])
    #expect(layout.visible(standard) == [.library("shows"), .nextUp, .hero, .recentlyAdded, .library("movies")])
}

@Test func rowsThatAreNotAvailableAreSkippedAndNewOnesFollow() {
    let layout = HomeLayout(order: [.library("gone"), .library("movies"), .hero, .recentlyAdded, .continueWatching, .nextUp])
    let available = HomeRowID.fixed + [.library("movies"), .library("new")]
    #expect(layout.visible(available) == [.library("movies"), .hero, .recentlyAdded, .continueWatching, .nextUp, .library("new")])
}

@Test func movingARowToTheTop() {
    var layout = HomeLayout()
    for _ in 0..<10 { layout.move(.library("movies"), by: -1, among: standard) }
    #expect(layout.visible(standard) == [.library("movies"), .hero, .continueWatching, .nextUp, .recentlyAdded, .library("shows")])
    layout.move(.library("movies"), by: 1, among: standard)
    #expect(layout.visible(standard).prefix(2) == [.hero, .library("movies")])
}

@Test func movingKeepsAnUnavailableRowsPlace() {
    var layout = HomeLayout(order: [.library("offline")])
    layout.move(.nextUp, by: -2, among: standard)
    #expect(layout.order.last == .library("offline"))
    #expect(layout.visible(standard + [.library("offline")]).first == .nextUp)
}

@Test func hidingAndShowingARow() {
    var layout = HomeLayout()
    layout.setHidden(.nextUp, true)
    #expect(!layout.visible(standard).contains(.nextUp))
    #expect(layout.ordered(standard).contains(.nextUp), "a hidden row keeps its place for the editor")
    layout.setHidden(.nextUp, false)
    #expect(layout.visible(standard) == standard)
}

@Test func aNewLayoutLeadsWithTheHero() {
    #expect(HomeLayout().visible(standard).first == .hero)
}

@Test func aPresetSavedBeforeTheHeroGetsItFirst() throws {
    let preset = try decode(#"{"v": 1, "id": "p1", "name": "Old", "home": {"order": ["library:movies", "nextUp"], "hidden": ["nextUp"]}}"#)
    #expect(preset.home.visible(standard) == [.hero, .library("movies"), .continueWatching, .recentlyAdded, .library("shows")])
    // Written before presets carried a version at all.
    let unversioned = try decode(#"{"id": "p2", "home": {"order": ["recentlyAdded"]}}"#)
    #expect(unversioned.home.visible(standard).prefix(2) == [.hero, .recentlyAdded])
}

@Test func aPresetThatPlacedTheHeroKeepsItWhereItWas() throws {
    var preset = Preset(id: "p1", name: "Mine")
    preset.home.move(.hero, by: 2, among: standard)
    preset.home.setHidden(.hero, true)
    let decoded = try JSONDecoder().decode(Preset.self, from: JSONEncoder().encode(preset))
    #expect(decoded.home.ordered(standard).prefix(3) == [.continueWatching, .nextUp, .hero])
    #expect(!decoded.home.visible(standard).contains(.hero))
    // A newer preset that left the banner unplaced is not touched.
    let newer = try decode(#"{"v": 2, "id": "p2", "home": {"order": ["nextUp"]}}"#)
    #expect(newer.home.order == [.nextUp])
}

@Test func rowIDsReadBackFromTheirRawValues() {
    for row in standard { #expect(HomeRowID(rawValue: row.rawValue) == row) }
    #expect(HomeRowID(rawValue: "library:") == nil)
    #expect(HomeRowID(rawValue: "discover") == nil)
}

@Test func aPresetSavedWithASideMenuOpensWithTheTopBar() throws {
    let preset = try decode(#"{"v": 4, "id": "p1", "name": "Mine", "navigation": "sideMenu", "palette": "black"}"#)
    #expect(preset.palette == .black)
    let json = String(decoding: try JSONEncoder().encode(preset), as: UTF8.self)
    #expect(!json.contains("navigation"), "written back without it: \(json)")
}
