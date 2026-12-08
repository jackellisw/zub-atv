import Foundation
import Testing
@testable import ZenPlayer

private func context(at position: TimeInterval = 60, paused: Bool = false, card: Bool = false) -> PlayerControls.Context {
    PlayerControls.Context(position: position, duration: 180, paused: paused, cardShowing: card)
}

@Test func selectShowsTheTransportBarThenTogglesPause() {
    var controls = PlayerControls()
    #expect(controls.handle(.select, context()) == [])
    #expect(controls.mode == .transport)
    #expect(controls.handle(.select, context()) == [.pause])
    #expect(controls.handle(.select, context(paused: true)) == [.play])
}

@Test func touchingTheSurfaceShowsTheTransportBar() {
    var controls = PlayerControls()
    #expect(controls.handle(.touched, context()) == [])
    #expect(controls.mode == .transport)
    controls.idle()
    #expect(controls.mode == .hidden)
}

@Test func playPauseAlwaysToggles() {
    var controls = PlayerControls()
    #expect(controls.handle(.playPause, context()) == [.pause])
    #expect(controls.mode == .transport)
    #expect(controls.handle(.playPause, context(paused: true)) == [.play])
}

@Test func leftAndRightSkipTenSecondsWhilePlaying() {
    var controls = PlayerControls()
    #expect(controls.handle(.right, context()) == [.skip(by: 10)])
    #expect(controls.handle(.left, context()) == [.skip(by: -10)])
    #expect(controls.mode == .transport)
}

@Test func whilePausedLeftAndRightStepAPreviewAndSelectCommitsIt() {
    var controls = PlayerControls()
    #expect(controls.handle(.right, context(paused: true)) == [])
    #expect(controls.handle(.right, context(paused: true)) == [])
    guard case .scrubbing(let scrub) = controls.mode else { Issue.record("not scrubbing"); return }
    #expect(scrub.target == 80)
    #expect(controls.handle(.select, context(paused: true)) == [.seek(to: 80), .play])
    #expect(controls.mode == .transport)
}

@Test func swipingScrubsFromThePausedFrameAndMenuCancels() {
    var controls = PlayerControls()
    #expect(controls.handle(.scrubBegan, context()) == [.pause])
    _ = controls.handle(.scrubMoved(0.25), context(paused: true))
    guard case .scrubbing(let scrub) = controls.mode else { Issue.record("not scrubbing"); return }
    #expect(scrub.target == 60 + 0.25 * 180, "a full swipe spans the whole of a short file")
    // A second swipe continues from where the first left the target.
    _ = controls.handle(.scrubBegan, context(paused: true))
    _ = controls.handle(.scrubMoved(-0.5), context(paused: true))
    guard case .scrubbing(let second) = controls.mode else { Issue.record("not scrubbing"); return }
    #expect(second.target == 15)
    #expect(controls.handle(.menu, context(paused: true)) == [.play], "cancel resumes what the swipe paused")
    #expect(controls.mode == .transport)
}

@Test func scrubTargetStaysInsideTheFile() {
    var controls = PlayerControls()
    _ = controls.handle(.scrubBegan, context(at: 170))
    _ = controls.handle(.scrubMoved(1), context(at: 170, paused: true))
    guard case .scrubbing(let scrub) = controls.mode else { Issue.record("not scrubbing"); return }
    #expect(scrub.target == 180)
    #expect(controls.handle(.left, context(paused: true)) == [])
    #expect(controls.handle(.playPause, context(paused: true)) == [.seek(to: 170), .play])
}

@Test func downMovesFocusToTheBarButtonsAndUpMovesItBack() {
    var controls = PlayerControls()
    _ = controls.handle(.select, context())
    _ = controls.handle(.down, context())
    #expect(controls.mode == .buttons(menu: nil))
    #expect(controls.handle(.select, context()) == [], "select belongs to the focused button")
    #expect(controls.handle(.right, context()) == [], "arrows move between the buttons, they do not skip")
    #expect(controls.handle(.playPause, context()) == [.pause])
    _ = controls.handle(.up, context())
    #expect(controls.mode == .transport)
}

@Test func aTrackMenuOpensFromTheButtonsAndClosesOnAChoice() {
    var controls = PlayerControls()
    controls.open(.subtitles)
    #expect(controls.mode == .hidden, "only a focused button opens a menu")
    _ = controls.handle(.down, context())
    controls.open(.subtitles)
    #expect(controls.mode == .buttons(menu: .subtitles))
    #expect(controls.handle(.up, context()) == [], "up moves through the menu's rows")
    #expect(controls.mode == .buttons(menu: .subtitles))
    controls.closeMenu()
    #expect(controls.mode == .buttons(menu: nil))
}

@Test func backClosesTheMenuThenHidesTheBarThenExits() {
    var controls = PlayerControls()
    _ = controls.handle(.down, context())
    controls.open(.audio)
    #expect(controls.handle(.menu, context()) == [])
    #expect(controls.mode == .buttons(menu: nil), "the bar stays, focus back on the button")
    #expect(controls.handle(.menu, context()) == [])
    #expect(controls.mode == .hidden)
    #expect(controls.handle(.menu, context()) == [.exit])

    _ = controls.handle(.select, context())
    #expect(controls.handle(.menu, context()) == [])
    #expect(controls.mode == .hidden, "Back on the transport bar hides it")
}

@Test func backCancelsAScrubBeforeHidingTheBar() {
    var controls = PlayerControls()
    _ = controls.handle(.right, context(paused: true))
    #expect(controls.handle(.menu, context(paused: true)) == [])
    #expect(controls.mode == .transport)
    #expect(controls.handle(.menu, context(paused: true)) == [])
    #expect(controls.mode == .hidden)
    #expect(controls.handle(.menu, context(paused: true)) == [.exit])
}

@Test func aSegmentCardTakesSelectAndMenu() {
    var controls = PlayerControls()
    #expect(controls.handle(.select, context(card: true)) == [.activateCard])
    #expect(controls.handle(.menu, context(card: true)) == [.dismissCard])
    #expect(controls.handle(.menu, context(card: false)) == [.exit])
}

@Test func idleHidesTheBarOnlyWhileNothingInItHasFocus() {
    var controls = PlayerControls()
    _ = controls.handle(.down, context())
    controls.idle()
    #expect(controls.mode == .buttons(menu: nil))
    controls.open(.subtitles)
    controls.idle()
    #expect(controls.mode == .buttons(menu: .subtitles))
    _ = controls.handle(.menu, context())
    _ = controls.handle(.up, context())
    controls.idle()
    #expect(controls.mode == .hidden)
}
