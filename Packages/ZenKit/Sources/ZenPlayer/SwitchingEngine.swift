import Foundation
import Observation
import os
import ZenCore
#if canImport(UIKit)
import UIKit
#endif

/// Plays each source through the engine `EngineChooser` picks for it, behind one `PlayerEngine`.
/// Apple's player gets the Dolby Vision it can show. When it fails, shows no frame in time, or
/// is asked for a track it cannot play, mpv takes the direct file over at the same position.
@MainActor @Observable
public final class SwitchingEngine: PlayerEngine {
    private struct Active {
        var kind: EngineKind
        var engine: any PlayerEngine
        /// How the engine reads the file, or why mpv plays it.
        var note: String
    }

    /// A track choice; nil in an optional `Choice` means none made yet, so the engine picks.
    private enum Choice: Equatable {
        case track(Int?)
        var index: Int? { if case .track(let index) = self { index } else { nil } }
    }

    /// Long enough for a display mode switch (`DisplayMatcher` waits up to 6 s) plus a remux start.
    public static let firstFrameTimeout: Duration = .seconds(12)

    private var active: Active?
    /// Between `load` and the engine choice, which waits for the track choices of the same turn.
    private var choosing = false
    @ObservationIgnored private var source: PlaybackSource?
    @ObservationIgnored private var audio: Choice?
    @ObservationIgnored private var subtitle: Choice?
    @ObservationIgnored private var engines: [EngineKind: any PlayerEngine] = [:]
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private let makeEngine: @MainActor (EngineKind) -> any PlayerEngine
    @ObservationIgnored private let hdrEligible: @MainActor () -> Bool
    @ObservationIgnored private let forced: EngineKind?
    @ObservationIgnored private let timeout: Duration
    #if canImport(UIKit)
    private let container = UIView()
    #endif

    /// `forced` skips the rule (a debug flag): native still needs a native form and playable tracks.
    public init(
        forced: EngineKind? = nil, hdrEligible: @escaping @MainActor () -> Bool, firstFrameTimeout: Duration = firstFrameTimeout,
        makeEngine: @escaping @MainActor (EngineKind) -> any PlayerEngine
    ) {
        self.forced = forced
        self.hdrEligible = hdrEligible
        timeout = firstFrameTimeout
        self.makeEngine = makeEngine
        #if canImport(UIKit)
        container.backgroundColor = .black
        #endif
    }

    // MARK: PlayerEngine

    public var state: PlayerState {
        guard !choosing, let active else { return choosing ? .loading : .idle }
        // A native failure is never the end: mpv takes the source over on the watchdog's next look.
        if active.kind == .native, case .failed = active.engine.state { return .loading }
        return active.engine.state
    }
    public var currentTime: TimeInterval { choosing ? source?.startPosition ?? 0 : active?.engine.currentTime ?? 0 }
    public var duration: TimeInterval? { choosing ? source?.runtime : active?.engine.duration ?? source?.runtime }
    public var bufferedRange: ClosedRange<TimeInterval>? { choosing ? nil : active?.engine.bufferedRange }
    public var selectedAudioIndex: Int? { choosing ? nil : active?.engine.selectedAudioIndex }
    public var selectedSubtitleIndex: Int? { choosing ? nil : active?.engine.selectedSubtitleIndex }

    public var stats: PlayerStats {
        guard !choosing, let active else { return PlayerStats() }
        var stats = active.engine.stats
        stats.engine = active.kind
        stats.engineNote = active.note
        return stats
    }

    #if canImport(UIKit)
    public var videoView: UIView { container }
    #endif

    public func load(_ source: PlaybackSource) {
        generation += 1
        watchdog?.cancel()
        self.source = source
        audio = nil
        subtitle = nil
        choosing = true
        let generation = generation
        // The controller applies remembered tracks right after `load`, in the same turn, and the
        // rule depends on them, so the choice runs on the next turn of the main actor.
        Task { [weak self] in self?.choose(generation) }
    }

    public func play() { active?.engine.play() }
    public func pause() { active?.engine.pause() }
    public func seek(to time: TimeInterval) { active?.engine.seek(to: time) }
    public func seek(by offset: TimeInterval) { active?.engine.seek(by: offset) }

    public func selectAudio(_ index: Int?) {
        audio = .track(index)
        guard !choosing, let active, let source else { return }
        guard active.kind == .native, let index else { return active.engine.selectAudio(index) }
        switch EngineChooser.tracks(for: source, audioIndex: index, subtitleIndex: subtitle?.index) {
        case .native(let copied): active.engine.selectAudio(copied)
        case .mpv(let reason): handOver(because: "audio \(index): \(reason.summary)")
        }
    }

    public func selectSubtitle(_ index: Int?) {
        subtitle = .track(index)
        guard !choosing, let active, let source else { return }
        guard active.kind == .native else { return active.engine.selectSubtitle(index) }
        switch EngineChooser.tracks(for: source, audioIndex: audio?.index, subtitleIndex: index) {
        case .native: active.engine.selectSubtitle(index)
        case .mpv(let reason): handOver(because: "subtitle \(index.map(String.init) ?? "off"): \(reason.summary)")
        }
    }

    public func stop() {
        generation += 1
        watchdog?.cancel()
        choosing = false
        active?.engine.stop()
    }

    // MARK: Choice and fallback

    private func choose(_ generation: Int) {
        guard generation == self.generation, choosing, let source else { return }
        choosing = false
        let (kind, note) = decide(source)
        start(kind, source, at: source.startPosition, note: note)
    }

    private func decide(_ source: PlaybackSource) -> (EngineKind, String) {
        let tracks = EngineChooser.tracks(for: source, audioIndex: audio?.index, subtitleIndex: subtitle?.index)
        switch forced {
        case .mpv?:
            return (.mpv, "forced")
        case .native?:
            if case .mpv(let reason) = tracks { return (.mpv, "forced native, but \(reason.summary)") }
            return (.native, "forced, \(Self.delivery(source))")
        case nil:
            let rule = EngineChooser.rule(for: source, audioIndex: audio?.index, subtitleIndex: subtitle?.index, hdrEligible: hdrEligible())
            switch rule {
            case .native: return (.native, Self.delivery(source))
            case .mpv(let reason): return (.mpv, reason.summary)
            }
        }
    }

    private func start(_ kind: EngineKind, _ source: PlaybackSource, at position: TimeInterval, note: String, paused: Bool = false) {
        let engine = engine(kind)
        if let active, active.kind != kind { active.engine.stop() }
        active = Active(kind: kind, engine: engine, note: note)
        #if canImport(UIKit)
        show(engine.videoView)
        #endif
        var source = source
        source.startPosition = position
        engine.load(source)
        if paused { engine.pause() }
        log.notice("\(source.title, privacy: .public) plays through \(kind.rawValue, privacy: .public) (\(note, privacy: .public)) from \(position, privacy: .public) s")
        switch kind {
        case .native:
            if case .native(let copied?) = EngineChooser.tracks(for: source, audioIndex: audio?.index, subtitleIndex: subtitle?.index) {
                engine.selectAudio(copied)
            }
            if audio == .track(nil) { engine.selectAudio(nil) }
            if let subtitle { engine.selectSubtitle(subtitle.index) }
            watch(engine)
        case .mpv:
            if let audio { engine.selectAudio(audio.index) }
            if let subtitle { engine.selectSubtitle(subtitle.index) }
        }
    }

    /// Watches the native engine for as long as it plays this source: a failure, or no first
    /// frame by the deadline, hands the source to mpv.
    private func watch(_ engine: any PlayerEngine) {
        watchdog?.cancel()
        let generation = generation
        let deadline = ContinuousClock.now + timeout
        watchdog = Task { [weak self, timeout = timeout] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, self.generation == generation, self.active?.engine === engine else { return }
                switch engine.state {
                case .failed(let error):
                    return self.handOver(because: Self.describe(error))
                case .loading where ContinuousClock.now >= deadline:
                    return self.handOver(because: "no first frame in \(timeout)")
                default:
                    continue
                }
            }
        }
    }

    /// Moves the current source from the native engine to mpv, at the same position.
    private func handOver(because reason: String) {
        guard let active, active.kind == .native, let source else { return }
        watchdog?.cancel()
        let state = active.engine.state
        let position = state == .loading || state == .idle ? source.startPosition : active.engine.currentTime
        log.error("native engine gave up on \(source.title, privacy: .public): \(reason, privacy: .public); mpv takes over at \(position, privacy: .public) s")
        start(.mpv, source, at: position, note: "fallback: \(reason)", paused: state == .paused)
    }

    private func engine(_ kind: EngineKind) -> any PlayerEngine {
        if let engine = engines[kind] { return engine }
        let engine = makeEngine(kind)
        engines[kind] = engine
        return engine
    }

    #if canImport(UIKit)
    private func show(_ view: UIView) {
        guard view.superview !== container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
    }
    #endif

    private static func delivery(_ source: PlaybackSource) -> String {
        switch source.native?.delivery {
        case .file?: "file"
        case .remux?: "HLS remux"
        case nil: "no native form"
        }
    }

    private static func describe(_ error: PlayerError) -> String {
        switch error {
        case .engineUnavailable(let reason), .playbackFailed(let reason): reason
        }
    }
}

#if os(tvOS)
import AVFoundation

extension SwitchingEngine {
    /// AVPlayer for the Dolby Vision it can show, mpv for everything else. `forced` is a debug flag.
    public convenience init(forced: EngineKind? = nil) {
        self.init(forced: forced, hdrEligible: { AVPlayer.eligibleForHDRPlayback }) { kind in
            switch kind {
            case .mpv: MPVEngine()
            case .native: AVEngine(forced: forced == .native)
            }
        }
    }
}
#endif

private let log = Logger(subsystem: "ZenPlayer", category: "engine")
