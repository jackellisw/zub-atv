import Foundation
import Testing
@testable import ZenPlayer

private let start = ContinuousClock.now

/// `seconds` after `start`.
private func context(
    at position: TimeInterval = 60, duration: TimeInterval = 180, paused: Bool = false, card: Bool = false, chapters: [TimeInterval] = [],
    seconds: Double = 0
) -> PlayerControls.Context {
    PlayerControls.Context(
        position: position, duration: duration, paused: paused, cardShowing: card, clickStops: chapters,
        now: start + .milliseconds(Int(seconds * 1000))
    )
}

extension PlayerControls {
    /// Presses select, left or right and lets go at once.
    mutating func click(_ input: RemoteInput, _ context: Context) -> [PlayerCommand] {
        handle(input, context) + handle(.released, context)
    }

    /// Holds left or right from `seconds` 0 to `seconds`, ticking every 30 ms as the controller
    /// does, and returns the commands the ticks and the release produced.
    mutating func hold(_ input: RemoteInput, for seconds: Double, at position: TimeInterval, duration: TimeInterval, paused: Bool)
        -> (ticks: [PlayerCommand], release: [PlayerCommand]) {
        var ticks = handle(input, context(at: position, duration: duration, paused: paused))
        var paused = paused
        for tick in stride(from: 0.03, through: seconds, by: 0.03) {
            let commands = handle(.holdTick, context(at: position, duration: duration, paused: paused, seconds: tick))
            if commands.contains(.pause) { paused = true }
            ticks += commands
        }
        return (ticks, handle(.released, context(at: position, duration: duration, paused: paused, seconds: seconds)))
    }
}

@Test func aShortHoldIsOneTenSecondSkip() {
    var controls = PlayerControls()
    let (ticks, release) = controls.hold(.right, for: 0.2, at: 60, duration: 180, paused: false)
    #expect(ticks == [])
    #expect(release == [.skip(by: 10)])
    #expect(controls.mode == .scrubber)
}

@Test func holdingRightScrubsFasterTheLongerItIsHeldAndSeeksOnceOnRelease() {
    var controls = PlayerControls()
    let (ticks, release) = controls.hold(.right, for: 3, at: 600, duration: 3600, paused: false)
    #expect(ticks == [.pause], "the scrub pauses once and seeks nothing while held")
    // 18 steps from 0.4 s to 2.95 s held: 11 of 10 s before 2 s, then 7 of 30 s.
    #expect(release == [.seek(to: 600 + 320), .play])
    #expect(controls.mode == .scrubber)
    #expect(controls.hold == nil)
}

@Test func theHeldScrubSpeedsUpInSteps() {
    #expect(PlayerControls.holdDistance(.milliseconds(399)) == nil)
    #expect(PlayerControls.holdDistance(.milliseconds(400)) == 10)
    #expect(PlayerControls.holdDistance(.milliseconds(549)) == 10)
    #expect(PlayerControls.holdDistance(.milliseconds(550)) == 20)
    #expect(PlayerControls.holdDistance(.seconds(3)) == 320)
    #expect(PlayerControls.holdDistance(.seconds(5)) == 920, "11 steps of 10 s, 13 of 30 s, 7 of 60 s")
}

@Test func holdingLeftStopsAtTheStart() {
    var controls = PlayerControls()
    let (_, release) = controls.hold(.left, for: 3, at: 150, duration: 180, paused: false)
    #expect(release == [.seek(to: 0), .play])
}

@Test func backWhileHoldingCancelsTheScrubAndResumes() {
    var controls = PlayerControls()
    #expect(controls.handle(.right, context()) == [])
    #expect(controls.handle(.holdTick, context(seconds: 1)) == [.pause])
    guard case .scrubbing(let scrub) = controls.mode else { Issue.record("not scrubbing"); return }
    #expect(scrub.target == 60 + 50, "five 10 s steps from 0.4 s to 1 s held")
    #expect(controls.handle(.menu, context(paused: true, seconds: 1.5)) == [.play])
    #expect(controls.mode == .scrubber)
    #expect(controls.handle(.released, context(seconds: 2)) == [], "letting go after Back seeks nothing")
    #expect(controls.mode == .scrubber)
}

@Test func holdingWhilePausedMovesOnFromTheScrubTarget() {
    var controls = PlayerControls()
    _ = controls.click(.right, context(paused: true))
    let (ticks, release) = controls.hold(.right, for: 0.45, at: 60, duration: 180, paused: true)
    #expect(ticks == [])
    #expect(release == [.seek(to: 80), .play])
}

@Test func selectTogglesPauseAndShowsTheScrubber() {
    var controls = PlayerControls()
    #expect(controls.click(.select, context()) == [.pause])
    #expect(controls.mode == .scrubber)
    #expect(controls.click(.select, context(paused: true)) == [.play])
    #expect(controls.mode == .scrubber)
}

@Test func touchingTheSurfaceShowsTheScrubberWithoutPausing() {
    var controls = PlayerControls()
    #expect(controls.handle(.touched, context()) == [])
    #expect(controls.mode == .scrubber)
    controls.idle()
    #expect(controls.mode == .hidden)
}

@Test func playPauseAlwaysToggles() {
    var controls = PlayerControls()
    #expect(controls.handle(.playPause, context()) == [.pause])
    #expect(controls.mode == .scrubber)
    #expect(controls.handle(.playPause, context(paused: true)) == [.play])
}

@Test func leftAndRightSkipTenSecondsWhilePlaying() {
    var controls = PlayerControls()
    #expect(controls.handle(.right, context()) == [], "a press is a click or a hold only once it ends")
    #expect(controls.handle(.released, context()) == [.skip(by: 10)])
    #expect(controls.click(.left, context()) == [.skip(by: -10)])
    #expect(controls.mode == .scrubber)
}

@Test func whilePausedLeftAndRightStepAPreviewAndSelectCommitsIt() {
    var controls = PlayerControls()
    #expect(controls.click(.right, context(paused: true)) == [])
    #expect(controls.click(.right, context(paused: true)) == [])
    guard case .scrubbing(let scrub) = controls.mode else { Issue.record("not scrubbing"); return }
    #expect(scrub.target == 80)
    #expect(controls.handle(.select, context(paused: true)) == [.seek(to: 80), .play])
    #expect(controls.mode == .scrubber)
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
    #expect(controls.mode == .scrubber)
}

@Test func scrubTargetStaysInsideTheFile() {
    var controls = PlayerControls()
    _ = controls.handle(.scrubBegan, context(at: 170))
    _ = controls.handle(.scrubMoved(1), context(at: 170, paused: true))
    guard case .scrubbing(let scrub) = controls.mode else { Issue.record("not scrubbing"); return }
    #expect(scrub.target == 180)
    #expect(controls.click(.left, context(paused: true)) == [])
    #expect(controls.handle(.playPause, context(paused: true)) == [.seek(to: 170), .play])
}

@Test func clicksJumpBetweenChaptersWhenTheyFollowChapters() {
    let chapters: [TimeInterval] = [0, 30, 60, 90]
    var controls = PlayerControls()
    #expect(controls.click(.right, context(at: 40, chapters: chapters)) == [.seek(to: 60)])
    #expect(controls.mode == .scrubber)
    #expect(controls.click(.left, context(at: 40, chapters: chapters)) == [.seek(to: 30)], "back to the start of the chapter playing")
    #expect(controls.click(.left, context(at: 31, chapters: chapters)) == [.seek(to: 0)], "just into a chapter, back goes to the one before")
    #expect(controls.click(.right, context(at: 95, chapters: chapters)) == [], "nothing after the last chapter")
}

@Test func whilePausedChapterClicksStepTheScrubTarget() {
    let chapters: [TimeInterval] = [0, 30, 60, 90]
    var controls = PlayerControls()
    #expect(controls.click(.right, context(at: 40, paused: true, chapters: chapters)) == [])
    #expect(controls.click(.right, context(at: 40, paused: true, chapters: chapters)) == [])
    guard case .scrubbing(let scrub) = controls.mode else { Issue.record("not scrubbing"); return }
    #expect(scrub.target == 90)
    #expect(controls.handle(.select, context(at: 40, paused: true, chapters: chapters)) == [.seek(to: 90), .play])
}

@Test func downOpensThePanelOnTheTabLastShownAndUpOrBackClosesIt() {
    var controls = PlayerControls()
    _ = controls.handle(.down, context())
    #expect(controls.mode == .panel(.info), "the first panel opens on Info")
    #expect(controls.handle(.select, context()) == [], "select belongs to the focused row")
    #expect(controls.click(.right, context()) == [], "arrows move focus in the panel, they do not skip")
    #expect(controls.handle(.playPause, context()) == [.pause])
    controls.show(.audio)
    #expect(controls.mode == .panel(.audio))
    #expect(controls.handle(.menu, context()) == [])
    #expect(controls.mode == .hidden, "Back closes the panel, not the player")

    _ = controls.handle(.down, context())
    #expect(controls.mode == .panel(.audio), "the panel reopens where it was left")
    _ = controls.handle(.up, context())
    #expect(controls.mode == .hidden)
    controls.show(.video)
    #expect(controls.mode == .hidden, "a tab shows only in an open panel")
}

@Test func aChosenChapterLeavesThePanelForTheScrubber() {
    var controls = PlayerControls()
    _ = controls.handle(.down, context())
    controls.leavePanel()
    #expect(controls.mode == .scrubber)
    controls.leavePanel()
    #expect(controls.mode == .scrubber, "only an open panel gives way")
}

@Test func backHidesTheScrubberThenExits() {
    var controls = PlayerControls()
    _ = controls.handle(.touched, context())
    #expect(controls.handle(.menu, context()) == [])
    #expect(controls.mode == .hidden)
    #expect(controls.handle(.menu, context()) == [.exit])
}

@Test func backCancelsAScrubBeforeHidingTheScrubber() {
    var controls = PlayerControls()
    _ = controls.click(.right, context(paused: true))
    #expect(controls.handle(.menu, context(paused: true)) == [])
    #expect(controls.mode == .scrubber)
    #expect(controls.handle(.menu, context(paused: true)) == [])
    #expect(controls.mode == .hidden)
    #expect(controls.handle(.menu, context(paused: true)) == [.exit])
}

@Test func aSegmentCardTakesSelectAndMenu() {
    var controls = PlayerControls()
    #expect(controls.click(.select, context(card: true)) == [.activateCard])
    #expect(controls.handle(.menu, context(card: true)) == [.dismissCard])
    #expect(controls.handle(.menu, context(card: false)) == [.exit])
}

@Test func idleHidesTheScrubberButNotThePanel() {
    var controls = PlayerControls()
    _ = controls.handle(.down, context())
    controls.idle()
    #expect(controls.mode == .panel(.info))
    _ = controls.handle(.menu, context())
    _ = controls.handle(.touched, context())
    controls.idle()
    #expect(controls.mode == .hidden)
}

@Test func holdingSelectPlaysAtDoubleSpeedUntilLetGo() {
    var controls = PlayerControls()
    #expect(controls.handle(.select, context()) == [], "select acts once it is let go or held")
    #expect(controls.handle(.holdTick, context(seconds: 0.3)) == [])
    #expect(controls.handle(.holdTick, context(seconds: 0.45)) == [.doubleSpeed(true)])
    #expect(controls.isDoubleSpeed)
    #expect(controls.handle(.holdTick, context(seconds: 1)) == [], "double speed starts once")
    #expect(controls.handle(.released, context(seconds: 2)) == [.doubleSpeed(false)], "letting go neither pauses nor shows the scrubber")
    #expect(controls.mode == .hidden)
    #expect(!controls.isDoubleSpeed)
}

@Test func holdingSelectWhilePausedIsAClick() {
    var controls = PlayerControls()
    _ = controls.handle(.select, context(paused: true))
    #expect(controls.handle(.holdTick, context(paused: true, seconds: 1)) == [])
    #expect(controls.handle(.released, context(paused: true, seconds: 1)) == [.play])
}

@Test func backWhileHoldingSelectReturnsToNormalSpeed() {
    var controls = PlayerControls()
    _ = controls.handle(.touched, context())
    _ = controls.handle(.select, context())
    _ = controls.handle(.holdTick, context(seconds: 0.5))
    #expect(controls.handle(.menu, context(seconds: 0.6)) == [.doubleSpeed(false)])
    #expect(controls.mode == .hidden, "Back also hid the scrubber")
    #expect(controls.handle(.released, context(seconds: 1)) == [])
}
