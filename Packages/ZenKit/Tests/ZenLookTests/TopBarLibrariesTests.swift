import Foundation
import Testing
import ZenCore
@testable import ZenLook

private func scratch() -> UserDefaults {
    let name = "zenlook-topbar-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

private func library(_ id: String, _ name: String, _ kind: LibraryKind = .shows) -> Library {
    Library(id: ItemID(rawValue: id), name: name, kind: kind)
}

@MainActor @Test func animeLibrariesStartHiddenAndTheRestShown() {
    let topBar = TopBarLibraries(defaults: scratch())
    #expect(topBar.isShown(library("1", "Movies", .movies)))
    #expect(topBar.isShown(library("2", "Shows")))
    #expect(!topBar.isShown(library("3", "Anime")))
    #expect(!topBar.isShown(library("4", "Anime Shows")))
    #expect(!topBar.isShown(library("5", "ANIME movies", .movies)))
}

@MainActor @Test func aChoiceOverridesTheDefaultAndOutlivesTheStore() {
    let defaults = scratch()
    let anime = library("3", "Anime")
    let shows = library("2", "Shows")
    let topBar = TopBarLibraries(defaults: defaults)
    topBar.setShown(true, for: anime)
    topBar.setShown(false, for: shows)
    let reopened = TopBarLibraries(defaults: defaults)
    #expect(reopened.isShown(anime))
    #expect(!reopened.isShown(shows))
    #expect(reopened.isShown(library("1", "Movies", .movies)), "a library nobody changed keeps its default")
}

@MainActor @Test func resetGoesBackToTheDefaults() {
    let defaults = scratch()
    let anime = library("3", "Anime")
    let topBar = TopBarLibraries(defaults: defaults)
    topBar.setShown(true, for: anime)
    topBar.reset()
    #expect(!topBar.isShown(anime))
    #expect(!TopBarLibraries(defaults: defaults).isShown(anime))
}
