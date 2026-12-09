import Foundation
import Testing
@testable import ZenLook

@MainActor
private func store(_ defaults: UserDefaults = scratch()) -> PresetStore { PresetStore(defaults: defaults) }

private func scratch() -> UserDefaults {
    let name = "zenlook-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@MainActor @Test func startsOnZen() {
    let presets = store()
    #expect(presets.look == .zen)
    #expect(presets.presets.map(\.name) == ["Zen", "Cinema", "Compact", "Netflix Style", "Apple TV Style", "Max Style", "Paramount+ Style"])
}

@MainActor @Test func aServiceStyleCopiesAndEditsLikeAnyPreset() {
    let defaults = scratch()
    let presets = store(defaults)
    presets.apply(Preset.netflixStyle.id)
    #expect(presets.look.navigation == .sideMenu)
    presets.edit { $0.navigation = .tabBar }
    #expect(presets.look.navigation == .tabBar)
    #expect(presets.active == .netflixStyle, "built-ins are read-only")
    let copy = presets.saveAsNew(named: "My Netflix")
    #expect(presets.look.hero == .billboard)
    #expect(presets.look.navigation == .tabBar)
    #expect(store(defaults).preset(copy)?.cards.numbersRanked == true)
}

@MainActor @Test func aStoreSavedByVersion2Opens() {
    let defaults = scratch()
    let saved = #"{"v":2,"id":"p1","name":"Mine","posterSize":"small","showsTitles":false}"#
    let edits = saved.replacingOccurrences(of: "small", with: "large")
    defaults.set(Data(#"{"v":2,"active":"p1","custom":[\#(saved)],"edits":\#(edits)}"#.utf8), forKey: "look")
    let presets = store(defaults)
    #expect(presets.activeID == "p1")
    #expect(presets.active.captions == .hidden)
    #expect(presets.look.posterSize == .large, "unsaved edits survive the upgrade")
    #expect(presets.look.captions == .hidden)
    #expect(presets.look.navigation == .tabBar)
}

@MainActor @Test func applyingABuiltInShowsItAsIs() {
    let presets = store()
    presets.apply(Preset.cinema.id)
    #expect(presets.look == .cinema)
    presets.apply("no-such-preset")
    #expect(presets.look == .cinema)
}

@MainActor @Test func editsShowAtOnceAndLeaveTheBuiltInAlone() {
    let presets = store()
    presets.edit { $0.accent = .teal }
    #expect(presets.look.accent == .teal)
    #expect(presets.look.id == Preset.zen.id)
    #expect(presets.active == .zen)
    presets.saveEdits()
    #expect(presets.active == .zen, "built-ins are read-only")
    presets.edit { $0.accent = Preset.zen.accent }
    #expect(presets.edits == nil, "changing back to the preset's value is no change")
}

@MainActor @Test func customPresetPersistsAcrossLaunches() {
    let defaults = scratch()
    let first = store(defaults)
    first.edit {
        $0.home.setHidden(.nextUp, true)
        $0.home.move(.library("movies"), by: -5, among: HomeRowID.fixed + [.library("movies")])
    }
    let id = first.saveAsNew(named: "  Mine ")

    let relaunched = store(defaults)
    #expect(relaunched.activeID == id)
    #expect(relaunched.look.name == "Mine")
    #expect(relaunched.look.home.visible(HomeRowID.fixed + [.library("movies")]) == [.library("movies"), .hero, .continueWatching, .recentlyAdded])
    #expect(relaunched.edits == nil)
}

@MainActor @Test func unsavedEditsSurviveARelaunch() {
    let defaults = scratch()
    store(defaults).edit { $0.posterSize = .large }
    #expect(store(defaults).look.posterSize == .large)
}

@MainActor @Test func savingEditsIntoACustomPreset() {
    let presets = store()
    let id = presets.saveAsNew(named: "Mine")
    presets.edit { $0.details = .minimal }
    presets.saveEdits()
    #expect(presets.edits == nil)
    #expect(presets.preset(id)?.details == .minimal)
    presets.edit { $0.details = .poster }
    presets.discardEdits()
    #expect(presets.look.details == .minimal)
}

@MainActor @Test func copyRenameAndDelete() {
    let presets = store()
    presets.apply(Preset.cinema.id)
    let copy = presets.saveAsNew(named: "Cinema Copy")
    #expect(presets.activeID == copy)
    #expect(presets.look.name == "Cinema Copy")
    #expect(presets.look.details == Preset.cinema.details)
    presets.apply(Preset.cinema.id)
    #expect(presets.preset(presets.saveAsNew(named: "cinema copy"))?.name == "cinema copy 2")

    presets.rename(copy, to: "Zen")
    #expect(presets.preset(copy)?.name == "Zen 2", "names stay unique")
    presets.rename(Preset.zen.id, to: "Calm")
    #expect(presets.preset(Preset.zen.id)?.name == "Zen", "built-ins cannot be renamed")

    presets.apply(copy)
    presets.delete(copy)
    #expect(presets.preset(copy) == nil)
    #expect(presets.activeID == Preset.zen.id)
    presets.delete(Preset.cinema.id)
    #expect(presets.preset(Preset.cinema.id) != nil, "built-ins cannot be deleted")
}

@MainActor @Test func damagedStoreFallsBackToZen() {
    let defaults = scratch()
    defaults.set(Data(#"{"v":9,"active":"gone","custom":[{"name":"no id"},{"id":"ok","name":"Kept"}]}"#.utf8), forKey: "look")
    let presets = store(defaults)
    #expect(presets.look == .zen)
    #expect(presets.custom.map(\.name) == ["Kept"])
    defaults.set(Data("not json".utf8), forKey: "look")
    #expect(store(defaults).look == .zen)
}

@MainActor @Test func resetForgetsEverything() {
    let defaults = scratch()
    let presets = store(defaults)
    presets.saveAsNew(named: "Mine")
    presets.reset()
    #expect(presets.look == .zen)
    #expect(store(defaults).custom.isEmpty)
}
