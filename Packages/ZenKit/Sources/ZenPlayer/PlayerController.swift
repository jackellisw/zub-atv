import CoreGraphics
import Foundation
import Observation
import os
import ZenCore

/// Runs one playback session: feeds remote input through `PlayerControls`, raises segment
/// cards, reports progress in order, applies remembered tracks, and moves on to the next
/// episode. The player screen draws its state and forwards input; it holds no logic.
@MainActor @Observable
public final class PlayerController {
    public let engine: any PlayerEngine
    public private(set) var source: PlaybackSource
    public private(set) var controls = PlayerControls() {
        didSet {
            let visible = switch controls.mode {
            case .scrubber, .scrubbing: true
            case .hidden, .panel: false
            }
            if engine.observesBuffer != visible { engine.observesBuffer = visible }
        }
    }
    public private(set) var overlay = SegmentOverlay()
    /// The source automatic next episode will play, once looked up.
    public private(set) var next: PlaybackSource?
    public private(set) var showsStats = false {
        didSet {
            if engine.collectsStats != showsStats { engine.collectsStats = showsStats }
        }
    }
    /// The trickplay thumbnail for the scrub target. Nil without a manifest: the screen shows the time only.
    public private(set) var preview: CGImage?
    /// Set once, when the session is over; the screen then dismisses.
    public private(set) var end: PlaybackEnd?
    public private(set) var settings: PlayerSettings {
        didSet { settingsStore.update { $0 = settings } }
    }
    /// Speed, timing and zoom as the viewer set them. Double speed while select is held is not one.
    public private(set) var adjustments = PlaybackAdjustments()

    /// The speed playing now, double while select is held.
    public var speed: Double { controls.isDoubleSpeed ? 2 : adjustments.speed }

    public static let controlsTimeout: Duration = .seconds(5)
    /// Audio and subtitle delays stop at this many seconds either way.
    public static let maxDelay: TimeInterval = 10

    @ObservationIgnored private let nextUp: (@Sendable (PlaybackSource) async -> PlaybackSource?)?
    @ObservationIgnored private let preferences: TrackPreferencesStore
    @ObservationIgnored private let settingsStore: PlayerSettingsStore
    @ObservationIgnored private let makeThumbnails: (TrickplayManifest) -> TrickplayThumbnails
    @ObservationIgnored private var thumbnails: TrickplayThumbnails?
    @ObservationIgnored private var schedule = ProgressSchedule()
    @ObservationIgnored private var nextLookup: Task<Void, Never>?
    @ObservationIgnored private var previewLookup: Task<Void, Never>?
    @ObservationIgnored private var previewTile: (sheet: Int, column: Int, row: Int)?
    /// Cached positive chapter starts so Timeline & remote input never allocate `chapters.map(\.start)` at 4–60 Hz.
    @ObservationIgnored public private(set) var chapterStarts: [TimeInterval] = []
    @ObservationIgnored public private(set) var positiveChapterStarts: [TimeInterval] = []
    /// Moves a held scrub on while left or right is down.
    @ObservationIgnored private var holdTicker: Task<Void, Never>?
    @ObservationIgnored private var lastInput = ContinuousClock.now
    @ObservationIgnored private var started = false
    @ObservationIgnored private let reports: AsyncStream<Report>.Continuation
    /// Delivers reports one at a time, so the server sees them in order. Finishes after the last one.
    @ObservationIgnored let reportsDelivered: Task<Void, Never>

    private enum Report: Sendable, CustomStringConvertible {
        case event(PlaybackEvent, PlaybackOrigin, duration: TimeInterval?)
        case played(PlaybackOrigin)

        /// `progress 40.0 s paused for server item 1c9b…`, for the log.
        var description: String {
            switch self {
            case .event(.started(let position), let origin, _): "started \(Self.seconds(position)) for \(Self.name(origin))"
            case .event(.progress(let position, let paused), let origin, _):
                "progress \(Self.seconds(position))\(paused ? " paused" : "") for \(Self.name(origin))"
            case .event(.stopped(let position), let origin, _): "stopped \(Self.seconds(position)) for \(Self.name(origin))"
            case .played(let origin): "played for \(Self.name(origin))"
            }
        }

        private static func seconds(_ time: TimeInterval) -> String { String(format: "%.1f s", time) }

        private static func name(_ origin: PlaybackOrigin) -> String {
            switch origin {
            case .server(let item, _, _): "server item \(item)"
            case .addon(let addon, let content): "addon \(addon) \(content)"
            }
        }
    }

    public init(
        session: PlaybackSession, engine: any PlayerEngine, preferences: TrackPreferencesStore, settings: PlayerSettingsStore,
        thumbnails: @escaping (TrickplayManifest) -> TrickplayThumbnails = { TrickplayThumbnails(manifest: $0) }
    ) {
        self.engine = engine
        self.preferences = preferences
        settingsStore = settings
        self.settings = settings.value
        adjustments = PlaybackAdjustments(zoom: settings.value.zoom)
        source = session.source
        nextUp = session.nextUp
        makeThumbnails = thumbnails
        let (stream, continuation) = AsyncStream.makeStream(of: Report.self)
        reports = continuation
        let reporter = session.reporter
        reportsDelivered = Task {
            for await report in stream {
                do {
                    switch report {
                    case .event(let event, let origin, let duration): try await reporter.report(event, for: origin, duration: duration)
                    case .played(let origin): try await reporter.markPlayed(origin)
                    }
                    log.notice("reported \(String(describing: report), privacy: .public)")
                } catch {
                    log.error("report \(String(describing: report), privacy: .public) failed: \(error, privacy: .public)")
                }
            }
        }
    }

    /// Starts the first source and drives the session until it ends.
    public func run() async {
        start()
        while end == nil, !Task.isCancelled {
            tick()
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// Loads the first source. Once only: SwiftUI can run the screen's task again as it
    /// tears the player down, and a second load would start playback behind the next screen.
    public func start() {
        guard !started else { return }
        started = true
        load(source)
    }

    public var duration: TimeInterval? { engine.duration ?? source.runtime }

    public var selectedAudio: AudioTrack? { source.audio.first { $0.index == engine.selectedAudioIndex } }

    /// When playback reaches the end, if it plays on from here.
    public func endsAt(_ now: Date = .now) -> Date? {
        Clock.endsAt(position: engine.currentTime, duration: duration, speed: speed, now: now)
    }

    /// Tabs available for the current source, without reading `currentTime` or `stats`.
    public var availablePanelTabs: [PanelTab] {
        PlayerPanel.availableTabs(for: source, supportsTimingOffsets: engine.supportsTimingOffsets)
    }

    /// The options panel's tabs and rows, as things stand.
    public func panel(at now: Date = .now) -> PlayerPanel {
        PlayerPanel(source: source, state: PlayerPanel.State(
            position: engine.currentTime, duration: duration, audio: engine.selectedAudioIndex, subtitle: engine.selectedSubtitleIndex,
            showsStats: showsStats, clickSkipsChapters: settings.clickSkipsChapters, adjustments: adjustments,
            supportsTimingOffsets: engine.supportsTimingOffsets, engine: engine.stats.engine, endsAt: endsAt(now)
        ))
    }

    /// Builds only the sections for `tab`, avoiding reading `currentTime` or `stats` for tabs
    /// (Subtitles, Audio, Video) that don't depend on playback time.
    public func panelSections(for tab: PanelTab, at now: Date = .now) -> [PanelSection] {
        let needsTime = (tab == .info || tab == .chapters)
        let position = needsTime ? engine.currentTime : 0
        let ends = tab == .info ? Clock.endsAt(position: position, duration: duration, speed: speed, now: now) : nil
        let engineKind = tab == .info ? engine.stats.engine : nil
        let built = PlayerPanel(source: source, state: PlayerPanel.State(
            position: position, duration: duration, audio: engine.selectedAudioIndex, subtitle: engine.selectedSubtitleIndex,
            showsStats: showsStats, clickSkipsChapters: settings.clickSkipsChapters, adjustments: adjustments,
            supportsTimingOffsets: engine.supportsTimingOffsets, engine: engineKind, endsAt: ends
        ))
        return built.tabs.first { $0.tab == tab }?.sections ?? []
    }

    // MARK: Input

    public func handle(_ input: RemoteInput, at now: ContinuousClock.Instant = .now) {
        guard end == nil else { return }
        lastInput = now
        let context = PlayerControls.Context(
            position: engine.currentTime, duration: duration, paused: engine.state == .paused, cardShowing: overlay.card != nil,
            clickStops: settings.clickSkipsChapters ? chapterStarts : [], now: now
        )
        // Mutate a local copy so `@Observable` only notifies views when `controls` actually changed
        // (eliminating 20-33 Hz SwiftUI invalidations during hold ticks between 150 ms steps).
        var nextControls = controls
        let commands = nextControls.handle(input, context)
        if nextControls != controls { controls = nextControls }
        for command in commands {
            apply(command, at: now)
        }
        if case .scrubbing(let scrub) = controls.mode {
            showPreviewIfNeeded(at: scrub.target)
        } else if previewTile != nil || preview != nil {
            previewLookup?.cancel()
            previewLookup = nil
            previewTile = nil
            if preview != nil { preview = nil }
        }
        if controls.hold != nil, holdTicker == nil {
            holdTicker = Task {
                while controls.hold != nil, end == nil, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                    handle(.holdTick)
                }
                holdTicker = nil
            }
        }
    }

    /// Focus moved to another tab of the options panel.
    public func show(_ tab: PanelTab, at now: ContinuousClock.Instant = .now) {
        lastInput = now
        controls.show(tab)
    }

    /// Select on a row of the options panel.
    public func perform(_ action: PanelAction, at now: ContinuousClock.Instant = .now) {
        guard end == nil else { return }
        lastInput = now
        switch action {
        case .subtitle(let index):
            let track = source.subtitles.first { $0.index == index }
            engine.selectSubtitle(track?.index)
            preferences.update { $0.remember(subtitle: track, audio: selectedAudio, in: source) }
            log.notice("chose subtitle \(track.map { "\($0.index) (\($0.language ?? "-"))" } ?? "off", privacy: .public) for \(self.memoryScope, privacy: .public)")
        case .audio(let index):
            guard let track = source.audio.first(where: { $0.index == index }) else { return }
            engine.selectAudio(track.index)
            preferences.update { $0.remember(audio: track, in: source) }
            log.notice("chose audio \(track.index) (\(track.language ?? "-", privacy: .public)) for \(self.memoryScope, privacy: .public)")
        case .chapter(let start):
            controls.leavePanel()
            seek(to: start, at: now)
            log.notice("chapter at \(start, privacy: .public)")
        case .clickSkipsChapters(let on):
            settings.clickSkipsChapters = on
        case .showStats(let on):
            showsStats = on
        case .speed(let speed):
            adjust { $0.speed = speed }
        case .audioDelay(let delay):
            adjust { $0.audioDelay = min(max(delay, -Self.maxDelay), Self.maxDelay) }
        case .subtitleDelay(let delay):
            adjust { $0.subtitleDelay = min(max(delay, -Self.maxDelay), Self.maxDelay) }
        case .zoom(let zoom):
            settings.zoom = zoom
            adjust { $0.zoom = zoom }
        }
    }

    /// The trickplay frame at `time`, for chapter cards. Nil without a manifest.
    /// Skips neighbour-sheet prefetching so random-access chapter cards don't thrash the sheet cache.
    public func thumbnail(at time: TimeInterval) async -> CGImage? {
        await thumbnails?.thumbnail(at: time, prefetchNeighbour: false)
    }

    /// Menu with nothing left to close, or the end of the last source.
    public func exit() {
        finish()
    }

    // MARK: Clock

    /// Called a few times a second: reports progress, moves the segment card, hides idle
    /// controls, and moves on when the countdown or the file runs out.
    public func tick(at now: ContinuousClock.Instant = .now) {
        guard end == nil else { return }
        let state = engine.state
        let position = engine.currentTime
        if let event = schedule.update(state, position: position, at: now) {
            report(event)
            if case .started = event { lookUpNext() }
        }
        // Mutate a local copy so `@Observable` only notifies views when the segment card actually changes
        // (eliminating continuous 4 Hz full-overlay redraws when no controls or cards are showing).
        var nextOverlay = overlay
        let advance = nextOverlay.update(position: position, duration: duration, segments: source.segments, hasNext: next != nil)
        if nextOverlay != overlay { overlay = nextOverlay }
        if advance {
            playNext()
            return
        }
        if state == .ended {
            if overlay.shouldAdvanceAtEnd(), next != nil { playNext() } else { finish() }
            return
        }
        if state == .playing, controls.mode == .scrubber, lastInput.duration(to: now) >= Self.controlsTimeout {
            controls.idle()
        }
    }

    // MARK: Internals

    private func apply(_ command: PlayerCommand, at now: ContinuousClock.Instant) {
        switch command {
        case .play: engine.play()
        case .pause: engine.pause()
        case .seek(let time): seek(to: time, at: now)
        case .skip(let offset):
            let target = max(0, engine.currentTime + offset)
            engine.seek(by: offset)
            if let event = schedule.seeked(to: target, at: now) { report(event) }
        case .activateCard:
            switch overlay.card {
            case .skip(let segment)?:
                log.notice("skip \(segment.kind.rawValue, privacy: .public) to \(segment.end, privacy: .public)")
                seek(to: segment.end, at: now)
            case .upNext?: playNext()
            case nil: break
            }
        case .doubleSpeed: engine.apply(applied)
        case .dismissCard: overlay.dismiss()
        case .exit: finish()
        }
    }

    private func adjust(_ change: (inout PlaybackAdjustments) -> Void) {
        change(&adjustments)
        engine.apply(applied)
        log.notice("adjusted: speed \(self.adjustments.speed, privacy: .public) audio \(self.adjustments.audioDelay, privacy: .public) s subtitles \(self.adjustments.subtitleDelay, privacy: .public) s zoom \(self.adjustments.zoom.rawValue, privacy: .public)")
    }

    /// What the engine plays with: the viewer's adjustments at the speed playing now.
    private var applied: PlaybackAdjustments {
        var applied = adjustments
        applied.speed = speed
        return applied
    }

    private func seek(to time: TimeInterval, at now: ContinuousClock.Instant) {
        engine.seek(to: time)
        if let event = schedule.seeked(to: time, at: now) { report(event) }
    }

    private func load(_ next: PlaybackSource) {
        source = next
        chapterStarts = next.chapters.map(\.start)
        positiveChapterStarts = chapterStarts.filter { $0 > 0 }
        self.next = nil
        nextLookup?.cancel()
        nextLookup = nil
        overlay = SegmentOverlay()
        controls = PlayerControls()
        schedule = ProgressSchedule()
        thumbnails = next.trickplay.map(makeThumbnails)
        previewLookup?.cancel()
        previewTile = nil
        preview = nil
        adjustments = PlaybackAdjustments(zoom: settings.zoom)
        engine.load(next)
        engine.apply(adjustments)
        guard let selection = preferences.preferences.pick(for: next) else { return }
        if let audio = selection.audio { engine.selectAudio(audio) }
        engine.selectSubtitle(selection.subtitle)
        log.notice("tracks for \(next.title, privacy: .public): audio \(selection.audio.map(String.init) ?? "-", privacy: .public) (\(selection.audioBasis.rawValue, privacy: .public)) subtitle \(selection.subtitle.map(String.init) ?? "off", privacy: .public) (\(selection.subtitleBasis.rawValue, privacy: .public))")
    }

    /// Looks up the next source once the current one is playing, so the lookup never
    /// competes with the first frame.
    private func lookUpNext() {
        guard let nextUp, nextLookup == nil else { return }
        let current = source
        nextLookup = Task {
            let found = await nextUp(current)
            guard !Task.isCancelled, source == current else { return }
            next = found
            log.notice("next up: \(found?.title ?? "nothing", privacy: .public)")
        }
    }

    private func playNext() {
        guard let next else { return finish() }
        stop(at: engine.currentTime, watched: true)
        log.notice("playing next: \(next.title, privacy: .public)")
        load(next)
    }

    private func finish() {
        guard end == nil else { return }
        let ended = engine.state == .ended
        let position = ended ? (duration ?? engine.currentTime) : engine.currentTime
        let watched = ended || ProgressSchedule.isWatched(position: position, duration: duration, segments: source.segments)
        stop(at: position, watched: watched)
        engine.stop()
        nextLookup?.cancel()
        previewLookup?.cancel()
        reports.finish()
        end = PlaybackEnd(source: source, position: position, watched: watched)
    }

    private func stop(at position: TimeInterval, watched: Bool) {
        guard schedule.hasStarted else { return }
        report(.stopped(position: position))
        if watched { reports.yield(.played(source.origin)) }
    }

    private func report(_ event: PlaybackEvent) {
        reports.yield(.event(event, source.origin, duration: duration))
    }

    /// Deduplicates scrub preview lookups by trickplay tile `(sheet, column, row)` so 60 Hz pan
    /// updates within the same ~10 s tile never spawn redundant actor hops, crops, or UI redraws.
    private func showPreviewIfNeeded(at time: TimeInterval) {
        guard let thumbnails, let manifest = source.trickplay else { return }
        let tile = manifest.locate(time)
        if let current = previewTile, current.sheet == tile.sheet, current.column == tile.column, current.row == tile.row {
            return
        }
        previewLookup?.cancel()
        previewTile = tile
        previewLookup = Task {
            let image = await thumbnails.thumbnail(at: time)
            guard !Task.isCancelled else { return }
            preview = image
        }
    }

    private var memoryScope: String { source.seriesID.map { "series \($0)" } ?? "all titles" }
}

private let log = Logger(subsystem: "ZenPlayer", category: "player")
