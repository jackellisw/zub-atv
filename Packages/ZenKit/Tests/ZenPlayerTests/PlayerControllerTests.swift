import CoreGraphics
import Foundation
import ImageIO
import Observation
import Synchronization
import Testing
import ZenCore
@testable import ZenPlayer

@MainActor @Observable
private final class FakeEngine: PlayerEngine {
    var state = PlayerState.idle
    var currentTime: TimeInterval = 0
    var duration: TimeInterval?
    var bufferedRange: ClosedRange<TimeInterval>?
    var selectedAudioIndex: Int?
    var selectedSubtitleIndex: Int?
    var stats = PlayerStats()
    var loaded: [String] = []
    var seeks: [TimeInterval] = []

    func load(_ source: PlaybackSource) {
        loaded.append(source.title)
        state = .loading
        currentTime = source.startPosition
        duration = source.runtime
    }
    func play() { state = .playing }
    func pause() { state = .paused }
    func seek(to time: TimeInterval) { seeks.append(time); currentTime = time }
    func seek(by offset: TimeInterval) { seeks.append(currentTime + offset); currentTime += offset }
    func selectAudio(_ index: Int?) { selectedAudioIndex = index }
    func selectSubtitle(_ index: Int?) { selectedSubtitleIndex = index }
    var supportsTimingOffsets: Bool { true }
    var applied = PlaybackAdjustments()
    func apply(_ adjustments: PlaybackAdjustments) { applied = adjustments }
    func stop() { state = .idle }
}

private final class Reporter: PlaybackReporter {
    let log = Mutex<[String]>([])
    func report(_ event: PlaybackEvent, for origin: PlaybackOrigin, duration: TimeInterval?) async throws {
        log.withLock { $0.append("\(Self.item(origin)) \(event)") }
    }
    func markPlayed(_ origin: PlaybackOrigin) async throws {
        log.withLock { $0.append("\(Self.item(origin)) played") }
    }
    static func item(_ origin: PlaybackOrigin) -> String {
        guard case .server(let item, _, _) = origin else { return "addon" }
        return item.rawValue
    }
}

private let english = SubtitleTrack(index: 3, language: "eng", codec: "subrip", externalURL: URL(string: "http://server/e.eng.srt"))
private let french = SubtitleTrack(index: 4, language: "fre", codec: "subrip", externalURL: URL(string: "http://server/e.fre.srt"))

private func episode(_ number: Int, segments: [MediaSegment] = [], startingAt start: TimeInterval = 0) -> PlaybackSource {
    PlaybackSource(
        url: URL(string: "http://server/e\(number).mkv")!, origin: .server(item: ItemID(rawValue: "e\(number)"), mediaSourceID: "m", playSessionID: "p"),
        title: "E\(number)", seriesID: "show", runtime: 120,
        audio: [AudioTrack(index: 1, language: "eng", codec: "aac", isDefault: true)], subtitles: [english, french],
        segments: segments, startPosition: start
    )
}

private let fakeSegments = [MediaSegment(kind: .intro, start: 5, end: 20), MediaSegment(kind: .outro, start: 100, end: 120)]

@MainActor
private struct Harness {
    let engine = FakeEngine()
    let reporter = Reporter()
    let controller: PlayerController
    let start = ContinuousClock.now
    var seconds: Double = 0

    init(_ source: PlaybackSource, next: [String: PlaybackSource] = [:], preferences: TrackPreferencesStore = Harness.freshPreferences(),
         settings: PlayerSettingsStore = PlayerSettingsStore(defaults: Harness.freshDefaults()), thumbnails: TrickplayThumbnails.Fetch? = nil) {
        let session = PlaybackSession(source: source, reporter: reporter, nextUp: next.isEmpty ? nil : { @Sendable current in next[current.title] })
        controller = PlayerController(session: session, engine: engine, preferences: preferences, settings: settings) { manifest in
            TrickplayThumbnails(manifest: manifest, fetch: thumbnails ?? { _ in throw URLError(.fileDoesNotExist) })
        }
        controller.start()
    }

    static func freshPreferences() -> TrackPreferencesStore {
        TrackPreferencesStore(defaults: freshDefaults())
    }

    static func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "PlayerControllerTests-\(UUID().uuidString)")!
    }

    var now: ContinuousClock.Instant { start + .milliseconds(Int(seconds * 1000)) }

    /// Plays for `duration` seconds of wall clock and media time, ticking four times a second.
    mutating func play(for duration: Double) async {
        engine.state = .playing
        for _ in 0..<Int(duration * 4) {
            seconds += 0.25
            engine.currentTime += 0.25
            controller.tick(at: now)
            await Task.yield()
            if controller.end != nil { return }
        }
    }

    func press(_ input: RemoteInput) { controller.handle(input, at: now) }

    /// Presses select, left or right and lets go at once.
    func click(_ input: RemoteInput) {
        press(input)
        press(.released)
    }

    /// Holds left or right down for `duration` seconds, ticking every 30 ms, without letting go.
    mutating func hold(_ input: RemoteInput, for duration: Double) {
        press(input)
        for _ in 0..<Int(duration / 0.03) {
            seconds += 0.03
            press(.holdTick)
        }
    }

    func reports() async -> [String] {
        await controller.reportsDelivered.value
        return reporter.log.withLock { $0 }
    }
}

@Test @MainActor func reportsStartProgressPauseSeekAndStopInOrder() async {
    var h = Harness(episode(1))
    await h.play(for: 21)                 // started at 0.25, progress at 10.25 and 20.25
    h.press(.playPause)                   // pause
    h.controller.tick(at: h.now)
    h.engine.state = .paused
    h.controller.tick(at: h.now)
    h.press(.playPause)                   // play
    h.click(.right)                       // skip ahead 10 s
    h.press(.menu)                        // hide the transport bar
    h.press(.menu)                        // exit
    let reports = await h.reports()
    #expect(reports == [
        "e1 started(position: 0.25)",
        "e1 progress(position: 10.25, paused: false)",
        "e1 progress(position: 20.25, paused: false)",
        "e1 progress(position: 21.0, paused: true)",
        "e1 progress(position: 31.0, paused: true)",
        "e1 stopped(position: 31.0)",
    ])
    #expect(h.controller.end == PlaybackEnd(source: episode(1), position: 31, watched: false))
    #expect(h.engine.state == .idle)
}

@Test @MainActor func aFinishedSessionNeverLoadsAgain() async {
    var h = Harness(episode(1))
    await h.play(for: 1)
    h.press(.menu)
    h.controller.start()
    await h.controller.run()
    #expect(h.engine.loaded == ["E1"])
    #expect(h.engine.state == .idle)
}

@Test @MainActor func exitingInTheCreditsMarksTheEpisodeWatched() async {
    var h = Harness(episode(1, segments: fakeSegments, startingAt: 95))
    await h.play(for: 6)
    h.press(.menu)                        // dismisses the Skip Credits card
    h.press(.menu)                        // exits
    let reports = await h.reports()
    #expect(reports.suffix(2) == ["e1 stopped(position: 101.0)", "e1 played"])
    #expect(h.controller.end?.watched == true)
}

@Test @MainActor func skipIntroSeeksToTheEndOfTheIntro() async {
    var h = Harness(episode(1, segments: fakeSegments))
    await h.play(for: 6)
    #expect(h.controller.overlay.card == .skip(fakeSegments[0]))
    h.click(.select)
    #expect(h.engine.seeks == [20])
    await h.play(for: 1)
    #expect(h.controller.overlay.card == nil)
}

@Test @MainActor func choosingASubtitleInThePanelShowsItAndKeepsThePanelOpen() async {
    var h = Harness(episode(1))
    await h.play(for: 1)
    h.press(.down)
    h.controller.show(.subtitles, at: h.now)
    #expect(h.controller.controls.mode == .panel(.subtitles))
    h.controller.perform(.subtitle(4), at: h.now)
    #expect(h.engine.selectedSubtitleIndex == 4)
    #expect(h.controller.controls.mode == .panel(.subtitles))
    let rows = h.controller.panel().sections(for: .subtitles).flatMap(\.rows)
    #expect(rows.filter(\.isSelected).map(\.id) == ["subtitle.4"])
}

@Test @MainActor func aChapterFromThePanelSeeksAndShowsTheScrubber() async {
    var source = episode(1)
    source.chapters = [Chapter(start: 0, name: "Cold Open"), Chapter(start: 60, name: "Act One")]
    var h = Harness(source)
    await h.play(for: 1)
    h.press(.down)
    h.controller.perform(.chapter(60), at: h.now)
    #expect(h.engine.seeks == [60])
    #expect(h.controller.controls.mode == .scrubber)
}

@Test @MainActor func clicksFollowChaptersOnceChosenAndTheChoiceIsKept() async {
    var source = episode(1)
    source.chapters = [Chapter(start: 0, name: nil), Chapter(start: 60, name: nil)]
    let defaults = Harness.freshDefaults()
    var h = Harness(source, settings: PlayerSettingsStore(defaults: defaults))
    await h.play(for: 1)
    h.click(.right)
    #expect(h.engine.seeks == [11], "ten seconds by default")
    h.controller.perform(.clickSkipsChapters(true), at: h.now)
    h.click(.right)
    #expect(h.engine.seeks == [11, 60])
    #expect(PlayerSettingsStore(defaults: defaults).value.clickSkipsChapters, "the choice outlives the session")
}

@Test @MainActor func theNextEpisodeStartsAfterTheCountdownWithTheRememberedSubtitle() async {
    var h = Harness(episode(1, segments: fakeSegments, startingAt: 90), next: ["E1": episode(2, segments: fakeSegments)])
    #expect(h.engine.selectedSubtitleIndex == nil, "no memory yet and no default subtitle: off")
    await h.play(for: 1)
    h.controller.perform(.subtitle(french.index), at: h.now)
    while h.controller.next == nil { await Task.yield() }
    await h.play(for: 10)                 // into the credits at 100
    guard case .upNext(let deadline)? = h.controller.overlay.card else { Issue.record("no Next Episode card"); return }
    #expect(deadline == 110)
    await h.play(for: 10)                 // the countdown runs out at 110

    #expect(h.engine.loaded == ["E1", "E2"])
    #expect(h.controller.source.title == "E2")
    #expect(h.engine.selectedSubtitleIndex == 4, "French, remembered for the show")
    await h.play(for: 1)
    h.press(.menu)
    let reports = await h.reports()
    #expect(reports == [
        "e1 started(position: 90.25)",
        "e1 progress(position: 100.25, paused: false)",
        "e1 stopped(position: 110.0)",
        "e1 played",
        // E2 loaded at 110 and sat in .loading until the harness played it again.
        "e2 started(position: 1.25)",
        "e2 stopped(position: 2.0)",
    ])
}

@Test @MainActor func menuCancelsTheCountdownAndTheEndClosesThePlayer() async {
    var h = Harness(episode(1, segments: fakeSegments, startingAt: 99), next: ["E1": episode(2)])
    await h.play(for: 0.25)
    while h.controller.next == nil { await Task.yield() }
    await h.play(for: 2)
    #expect(h.controller.overlay.card != nil)
    h.press(.menu)
    #expect(h.controller.overlay.card == nil)
    await h.play(for: 18)
    h.engine.state = .ended
    h.controller.tick(at: h.now)
    #expect(h.engine.loaded == ["E1"])
    #expect(h.controller.end == PlaybackEnd(source: episode(1, segments: fakeSegments, startingAt: 99), position: 120, watched: true))
}

@Test @MainActor func nextEpisodeFromTheCardCountsTheEpisodeWatched() async {
    var h = Harness(episode(1, startingAt: 85), next: ["E1": episode(2)])
    await h.play(for: 0.25)
    while h.controller.next == nil { await Task.yield() }
    await h.play(for: 6)                  // 91.25: inside the last 30 s, 76% in
    #expect(h.controller.overlay.card == .upNext(deadline: 120))
    h.click(.select)
    #expect(h.controller.source.title == "E2")
    h.press(.menu)
    let reports = await h.reports()
    #expect(reports.contains("e1 played"))
}

@Test @MainActor func scrubbingWhilePausedShowsTheTrickplayThumbnail() async throws {
    var source = episode(1)
    source.trickplay = TrickplayManifest(
        thumbnailWidth: 4, thumbnailHeight: 2, columns: 2, rows: 2, count: 12, interval: 10, sheetURLTemplate: "http://server/{sheet}.jpg"
    )
    let sheet = try #require(pngSheet(width: 8, height: 4))
    var h = Harness(source, thumbnails: { _ in sheet })
    await h.play(for: 1)
    h.press(.playPause)
    h.engine.state = .paused
    h.click(.right)
    guard case .scrubbing(let scrub) = h.controller.controls.mode else { Issue.record("not scrubbing"); return }
    #expect(scrub.target == 11)
    for _ in 0..<100 where h.controller.preview == nil { try await Task.sleep(for: .milliseconds(10)) }
    #expect(h.controller.preview?.width == 4)
    h.press(.select)
    #expect(h.engine.seeks == [11])
    #expect(h.controller.preview == nil)
}

@Test @MainActor func holdingRightPausesScrubsAndSeeksOnceWhenLetGo() async {
    var h = Harness(episode(1))
    await h.play(for: 1)
    h.hold(.right, for: 1.05)
    #expect(h.engine.state == .paused)
    #expect(h.engine.seeks == [], "nothing seeks while the scrub moves")
    guard case .scrubbing(let scrub) = h.controller.controls.mode else { Issue.record("not scrubbing"); return }
    #expect(scrub.target == 1 + 50)
    h.press(.released)
    #expect(h.engine.seeks == [51])
    #expect(h.engine.state == .playing)
}

@Test @MainActor func backWhileHoldingLeavesThePlayheadAndPlaysOn() async {
    var h = Harness(episode(1))
    await h.play(for: 1)
    h.hold(.right, for: 1.05)
    h.press(.menu)
    h.press(.released)
    #expect(h.engine.seeks == [])
    #expect(h.engine.state == .playing)
    #expect(h.controller.controls.mode == .scrubber)
    #expect(h.controller.end == nil, "Back cancelled the scrub and stayed in the player")
}

@Test @MainActor func theScrubberHidesAfterFiveIdleSeconds() async {
    var h = Harness(episode(1))
    await h.play(for: 1)
    h.press(.touched)
    #expect(h.controller.controls.mode == .scrubber)
    await h.play(for: 4.75)
    #expect(h.controller.controls.mode == .scrubber)
    await h.play(for: 0.5)
    #expect(h.controller.controls.mode == .hidden)
}

private func pngSheet(width: Int, height: Int) -> Data? {
    guard let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ), let image = context.makeImage() else { return nil }
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination) ? data as Data : nil
}

@Test @MainActor func holdingSelectDoublesTheSpeedTheViewerChose() async {
    var h = Harness(episode(1))
    await h.play(for: 1)
    h.controller.perform(.speed(1.5), at: h.now)
    #expect(h.engine.applied.speed == 1.5)
    h.hold(.select, for: 0.6)
    #expect(h.engine.applied.speed == 2)
    #expect(h.controller.speed == 2)
    h.press(.released)
    #expect(h.engine.applied.speed == 1.5, "letting go returns to the chosen speed")
    #expect(h.engine.state == .playing, "a hold is not a click: playback never paused")
}

@Test @MainActor func timingResetsForTheNextFileButZoomIsKept() async {
    let defaults = Harness.freshDefaults()
    var h = Harness(episode(1, segments: fakeSegments), next: ["E1": episode(2)], settings: PlayerSettingsStore(defaults: defaults))
    await h.play(for: 1)
    h.controller.perform(.subtitleDelay(0.3), at: h.now)
    h.controller.perform(.audioDelay(-20), at: h.now)
    h.controller.perform(.zoom(.fill), at: h.now)
    #expect(h.engine.applied.subtitleDelay == 0.3)
    #expect(h.engine.applied.audioDelay == -PlayerController.maxDelay, "delays stop at ten seconds")
    #expect(h.engine.applied.zoom == .fill)

    h.engine.currentTime = 100
    await h.play(for: 11)
    #expect(h.engine.loaded == ["E1", "E2"])
    #expect(h.engine.applied.subtitleDelay == 0)
    #expect(h.engine.applied.audioDelay == 0)
    #expect(h.engine.applied.zoom == .fill)
    #expect(PlayerSettingsStore(defaults: defaults).value.zoom == .fill, "zoom outlives the session")
}
