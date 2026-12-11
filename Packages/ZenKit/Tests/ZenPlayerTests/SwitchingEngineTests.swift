import Foundation
import Observation
import Testing
import ZenCore
@testable import ZenPlayer

/// Records what the switching engine asks of it; tests move its state by hand.
@MainActor @Observable
private final class FakeEngine: PlayerEngine {
    var state = PlayerState.idle
    var currentTime: TimeInterval = 0
    var duration: TimeInterval?
    var bufferedRange: ClosedRange<TimeInterval>?
    var selectedAudioIndex: Int?
    var selectedSubtitleIndex: Int?
    var stats = PlayerStats()
    var loads: [(url: URL, start: TimeInterval)] = []
    var stops = 0
    var paused = false

    func load(_ source: PlaybackSource) {
        loads.append((source.url, source.startPosition))
        state = .loading
        currentTime = source.startPosition
        paused = false
    }
    func play() { paused = false }
    func pause() { paused = true }
    func seek(to time: TimeInterval) { currentTime = time }
    func seek(by offset: TimeInterval) { currentTime += offset }
    func selectAudio(_ index: Int?) { selectedAudioIndex = index }
    func selectSubtitle(_ index: Int?) { selectedSubtitleIndex = index }
    var supportsTimingOffsets: Bool { false }
    var applied: PlaybackAdjustments?
    func apply(_ adjustments: PlaybackAdjustments) { applied = adjustments }
    func stop() { stops += 1; state = .idle }
}

private let dolbyVision = source(range: .dolbyVision(profile: 8, compatibleWith: .hdr10))
private let hdr10 = source(range: .hdr10)

private func source(range: DynamicRange, native: Bool = true) -> PlaybackSource {
    PlaybackSource(
        url: URL(string: "http://server/file.mkv")!, origin: .server(item: "i", mediaSourceID: "m", playSessionID: "p"), title: "Film",
        runtime: 600, video: VideoTrack(codec: "hevc", width: 3840, height: 2160, frameRate: 23.976, range: range),
        audio: [
            AudioTrack(index: 1, language: "eng", codec: "truehd", isDefault: true),
            AudioTrack(index: 2, language: "eng", codec: "ac3"),
        ],
        subtitles: [SubtitleTrack(index: 3, codec: "subrip"), SubtitleTrack(index: 4, codec: "pgssub")],
        startPosition: 15,
        native: native ? NativeSource(
            delivery: .remux, variants: [.init(audioIndex: 2, url: URL(string: "http://server/master.m3u8")!)], subtitleOptions: [3]
        ) : nil
    )
}

@MainActor
private final class Harness {
    var made: [EngineKind: FakeEngine] = [:]
    var hdrEligible = true
    lazy var engine = SwitchingEngine(forced: forced, hdrEligible: { [unowned self] in hdrEligible }, firstFrameTimeout: .milliseconds(300)) {
        [unowned self] kind in
        let engine = FakeEngine()
        made[kind] = engine
        return engine
    }
    let forced: EngineKind?

    init(forced: EngineKind? = nil) { self.forced = forced }

    var native: FakeEngine? { made[.native] }
    var mpv: FakeEngine? { made[.mpv] }

    /// Loads `source` and lets the engine choice run, as the controller does with its remembered tracks.
    func play(_ source: PlaybackSource, audio: Int? = nil, subtitle: Int? = nil) async {
        engine.load(source)
        if let audio { engine.selectAudio(audio) }
        engine.selectSubtitle(subtitle)
        #expect(engine.state == .loading)
        await settle { $0.engine.stats.engine != nil }
    }

    func settle(_ condition: (Harness) -> Bool) async {
        for _ in 0..<200 where !condition(self) {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition(self))
    }
}

@MainActor @Test func dolbyVisionPlaysNativelyWithTheCopiedTrack() async {
    let h = Harness()
    await h.play(dolbyVision)
    #expect(h.native?.loads.map(\.url.absoluteString) == ["http://server/file.mkv"], "the native engine picks its variant itself")
    #expect(h.native?.loads.first?.start == 15)
    #expect(h.native?.selectedAudioIndex == 2, "TrueHD swapped for the AC-3 track in the same language")
    #expect(h.mpv == nil, "mpv is never created")
    #expect(h.engine.stats.engine == .native)
    #expect(h.engine.stats.engineNote == "HLS remux")
}

@MainActor @Test func everythingElsePlaysThroughMPVWithTheReason() async {
    let h = Harness()
    await h.play(hdr10, audio: 1)
    #expect(h.native == nil)
    #expect(h.mpv?.loads.first?.url.absoluteString == "http://server/file.mkv")
    #expect(h.mpv?.selectedAudioIndex == 1, "mpv decodes TrueHD itself")
    #expect(h.engine.stats.engine == .mpv)
    #expect(h.engine.stats.engineNote == "not Dolby Vision 5 or 8")

    let dark = Harness()
    dark.hdrEligible = false
    await dark.play(dolbyVision)
    #expect(dark.engine.stats.engineNote == "display not HDR eligible")
}

@MainActor @Test func choicesMadeRightAfterLoadDecideTheEngine() async {
    let h = Harness()
    await h.play(dolbyVision, subtitle: 4)
    #expect(h.native == nil, "a PGS choice never starts AVPlayer")
    #expect(h.mpv?.selectedSubtitleIndex == 4)
    #expect(h.engine.stats.engineNote == "subtitle needs mpv")
}

@MainActor @Test func forcedEngineSkipsTheRuleButNotTheTracks() async {
    let native = Harness(forced: .native)
    await native.play(hdr10)
    #expect(native.engine.stats.engine == .native)
    #expect(native.engine.stats.engineNote == "forced, HLS remux")

    let noForm = Harness(forced: .native)
    await noForm.play(source(range: .hdr10, native: false))
    #expect(noForm.engine.stats.engine == .mpv)
    #expect(noForm.engine.stats.engineNote == "forced native, but no stream-copy form for AVPlayer")

    let mpv = Harness(forced: .mpv)
    await mpv.play(dolbyVision)
    #expect(mpv.native == nil)
    #expect(mpv.engine.stats.engineNote == "forced")
}

@MainActor @Test func nativeFailureBeforeTheFirstFrameFallsBackToTheFile() async {
    let h = Harness()
    await h.play(dolbyVision, audio: 1, subtitle: 3)
    h.native?.state = .failed(.playbackFailed("HTTP 500"))
    #expect(h.engine.state == .loading, "the screen never sees a failure mpv is about to replace")
    await h.settle { $0.mpv != nil }
    #expect(h.mpv?.loads.map(\.url.absoluteString) == ["http://server/file.mkv"])
    #expect(h.mpv?.loads.first?.start == 15, "from the start position")
    #expect(h.mpv?.selectedAudioIndex == 1, "the viewer's TrueHD choice, not the substitute")
    #expect(h.mpv?.selectedSubtitleIndex == 3)
    #expect(h.native?.stops == 1)
    #expect(h.engine.stats.engine == .mpv)
    #expect(h.engine.stats.engineNote == "fallback: HTTP 500")
}

@MainActor @Test func noFirstFrameInTimeFallsBack() async {
    let h = Harness()
    await h.play(dolbyVision)
    #expect(h.native?.state == .loading)
    await h.settle { $0.mpv != nil }
    #expect(h.engine.stats.engineNote == "fallback: no first frame in 0.3 seconds")
}

@MainActor @Test func aFirstFrameInTimeKeepsTheNativeEngine() async {
    let h = Harness()
    await h.play(dolbyVision)
    h.native?.state = .playing
    try? await Task.sleep(for: .milliseconds(500))
    #expect(h.mpv == nil)
}

@MainActor @Test func failureDuringPlaybackResumesAtThePosition() async {
    let h = Harness()
    await h.play(dolbyVision)
    h.native?.state = .paused
    h.native?.currentTime = 42
    h.native?.state = .failed(.playbackFailed("network lost"))
    await h.settle { $0.mpv != nil }
    #expect(h.mpv?.loads.first?.start == 42)
}

@MainActor @Test func pausedPlaybackStaysPausedAfterAHandOver() async {
    let h = Harness()
    await h.play(dolbyVision)
    h.native?.state = .paused
    h.native?.currentTime = 30
    h.engine.selectSubtitle(4)
    #expect(h.mpv?.loads.first?.start == 30, "a PGS choice moves to mpv at once")
    #expect(h.mpv?.paused == true)
    #expect(h.mpv?.selectedSubtitleIndex == 4)
}

@MainActor @Test func choicesTheNativeEngineCanPlayStayNative() async {
    let h = Harness()
    await h.play(dolbyVision)
    h.native?.state = .playing
    h.engine.selectSubtitle(3)
    h.engine.selectAudio(1)
    #expect(h.mpv == nil)
    #expect(h.native?.selectedSubtitleIndex == 3)
    #expect(h.native?.selectedAudioIndex == 2)
}

@MainActor @Test func mpvFailingIsTheEnd() async {
    let h = Harness()
    await h.play(dolbyVision)
    h.native?.state = .failed(.playbackFailed("bad"))
    await h.settle { $0.mpv != nil }
    h.mpv?.state = .failed(.playbackFailed("also bad"))
    try? await Task.sleep(for: .milliseconds(300))
    #expect(h.engine.state == .failed(.playbackFailed("also bad")))
    #expect(h.mpv?.loads.count == 1)
    #expect(h.native?.loads.count == 1)
}

@MainActor @Test func eachSourceIsChosenAfresh() async {
    let h = Harness()
    await h.play(dolbyVision)
    h.native?.state = .failed(.playbackFailed("bad"))
    await h.settle { $0.mpv != nil }
    await h.play(dolbyVision)
    await h.settle { $0.engine.stats.engine == .native }
    #expect(h.native?.loads.count == 2)
    #expect(h.mpv?.stops == 1, "mpv stops when the next source goes native")
}

@MainActor @Test func adjustmentsFollowPlaybackToTheEngineThatTakesOver() async {
    let h = Harness()
    await h.play(dolbyVision)
    var adjustments = PlaybackAdjustments(zoom: .fill)
    adjustments.speed = 1.5
    h.engine.apply(adjustments)
    #expect(h.native?.applied == adjustments)
    h.engine.selectSubtitle(4)
    #expect(h.mpv?.applied == adjustments, "mpv took over at the same speed and zoom")
}
