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
    #expect(preset.showsTitles)
    #expect(preset.details == .backdrop)
    #expect(preset.background == .solid)
    #expect(preset.grids == GridStyles())
    #expect(preset.home == HomeLayout())
}

@Test func presetFromANewerVersionIgnoresWhatItDoesNotKnow() throws {
    let preset = try decode("""
    {"v": 7, "id": "p1", "name": "Future", "posterSize": "huge", "details": "poster", "sparkles": true,
     "grids": {"movies": "carousel", "shows": "list", "libraries": {"lib1": "list", "lib2": "wall"}},
     "home": {"order": ["discover", "library:lib1", "nextUp"], "hidden": ["nextUp", "trending"]}}
    """)
    #expect(preset.posterSize == .medium, "an unknown size falls back to the default")
    #expect(preset.details == .poster)
    #expect(preset.grids.movies == .poster)
    #expect(preset.grids.shows == .list)
    #expect(preset.grids.libraries == ["lib1": .list])
    #expect(preset.home.order == [.library("lib1"), .nextUp])
    #expect(preset.home.hidden == [.nextUp])
}

@Test func presetRoundTrips() throws {
    var preset = Preset.compact
    preset.id = "p2"
    preset.name = "Round Trip"
    preset.accent = .amber
    preset.home = HomeLayout(order: [.library("lib1"), .continueWatching], hidden: [.nextUp])
    preset.grids.libraries["lib9"] = .landscape
    let data = try JSONEncoder().encode(preset)
    let decoded = try JSONDecoder().decode(Preset.self, from: data)
    #expect(decoded == preset)
    #expect(String(decoding: data, as: UTF8.self).contains(#""v":2"#))
}

@Test func presetWithoutAnIDDoesNotDecode() {
    #expect(throws: DecodingError.self) { try decode(#"{"name": "Nameless"}"#) }
}

@Test func builtInsMatchTheirDescriptions() {
    let movies = Library(id: "m", name: "Movies", kind: .movies)
    let shows = Library(id: "s", name: "Shows", kind: .shows)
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
