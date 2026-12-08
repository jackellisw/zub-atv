import Foundation
import Testing
import ZenCore
@testable import ZenPlayer

private let recap = MediaSegment(kind: .recap, start: 0, end: 4)
private let intro = MediaSegment(kind: .intro, start: 5, end: 20)
private let outro = MediaSegment(kind: .outro, start: 100, end: 120)

/// Plays from `from` to `to` in quarter seconds, as the controller's clock does.
@discardableResult
private func play(_ overlay: inout SegmentOverlay, from: TimeInterval, to: TimeInterval, segments: [MediaSegment], hasNext: Bool = true, duration: TimeInterval = 120) -> TimeInterval? {
    for step in stride(from: from, through: to, by: 0.25) {
        if overlay.update(position: step, duration: duration, segments: segments, hasNext: hasNext) { return step }
    }
    return nil
}

@Test func introAndRecapRaiseSkipCardsOnlyInsideTheSegment() {
    var overlay = SegmentOverlay()
    let segments = [recap, intro, outro]
    play(&overlay, from: 0, to: 1, segments: segments)
    #expect(overlay.card == .skip(recap))
    play(&overlay, from: 4, to: 4.5, segments: segments)
    #expect(overlay.card == nil)
    play(&overlay, from: 5, to: 19.75, segments: segments)
    #expect(overlay.card == .skip(intro))
    play(&overlay, from: 20, to: 21, segments: segments)
    #expect(overlay.card == nil)
}

@Test func outroCountsDownTenSecondsThenAsksForTheNextEpisode() {
    var overlay = SegmentOverlay()
    let advancedAt = play(&overlay, from: 95, to: 119, segments: [intro, outro])
    #expect(advancedAt == 110)
}

@Test func countdownReadsFromThePlayPosition() {
    var overlay = SegmentOverlay()
    overlay.update(position: 103, duration: 120, segments: [outro], hasNext: true)
    #expect(overlay.countdown(at: 103) == 10, "entered by a seek: the full countdown is left")
    overlay.update(position: 106.5, duration: 120, segments: [outro], hasNext: true)
    #expect(overlay.countdown(at: 106.5) == 6.5)
}

@Test func withoutAnOutroNextEpisodeShowsForTheLastThirtySecondsAndWaitsForTheEnd() {
    var overlay = SegmentOverlay()
    #expect(play(&overlay, from: 80, to: 89.75, segments: [intro]) == nil)
    #expect(overlay.card == nil)
    #expect(play(&overlay, from: 90, to: 119.75, segments: [intro]) == nil, "never cuts the last seconds of the episode")
    #expect(overlay.card == .upNext(deadline: 120))
    #expect(overlay.shouldAdvanceAtEnd())
}

@Test func withNothingNextTheOutroOffersSkipCredits() {
    var overlay = SegmentOverlay()
    #expect(play(&overlay, from: 99, to: 119, segments: [outro], hasNext: false) == nil)
    #expect(overlay.card == .skip(outro))
    #expect(!overlay.shouldAdvanceAtEnd())

    var movie = SegmentOverlay()
    play(&movie, from: 80, to: 119, segments: [], hasNext: false)
    #expect(movie.card == nil, "a movie with no segments shows nothing")
}

@Test func menuCancelsTheCountdownUntilPlaybackLeavesTheWindow() {
    var overlay = SegmentOverlay()
    play(&overlay, from: 100, to: 101, segments: [outro])
    overlay.dismiss()
    #expect(overlay.card == nil)
    #expect(play(&overlay, from: 101, to: 119.75, segments: [outro]) == nil, "cancelled: no automatic next episode")
    #expect(!overlay.shouldAdvanceAtEnd())

    // Seeking back before the credits and playing into them again offers it again.
    play(&overlay, from: 90, to: 101, segments: [outro])
    #expect(overlay.card == .upNext(deadline: 110))
}

@Test func aDismissedSkipCardComesBackOnTheNextIntro() {
    var overlay = SegmentOverlay()
    play(&overlay, from: 5, to: 6, segments: [intro])
    overlay.dismiss()
    play(&overlay, from: 6, to: 19, segments: [intro])
    #expect(overlay.card == nil)
    play(&overlay, from: 30, to: 31, segments: [intro])
    play(&overlay, from: 5, to: 6, segments: [intro])
    #expect(overlay.card == .skip(intro))
}

@Test func nextEpisodeAppearsOnlyOnceTheNextSourceIsKnown() {
    var overlay = SegmentOverlay()
    play(&overlay, from: 100, to: 101, segments: [outro], hasNext: false)
    #expect(overlay.card == .skip(outro))
    // The lookup lands while the credits play: Skip Credits becomes Next Episode at once.
    overlay.update(position: 101.25, duration: 120, segments: [outro], hasNext: true)
    #expect(overlay.card == .upNext(deadline: 111.25))
}
