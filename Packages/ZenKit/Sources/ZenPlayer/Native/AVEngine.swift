#if os(tvOS)
import AVFoundation
import Observation
import os
import UIKit
import ZenCore

/// Plays a source's native form (`PlaybackSource.native`: the MP4 itself, or the server's HLS
/// copy remux) through AVPlayer, the one path on Apple TV that shows Dolby Vision as Dolby
/// Vision. `SwitchingEngine` decides when it plays and takes over when it cannot.
@MainActor @Observable
public final class AVEngine: PlayerEngine {
    public private(set) var state: PlayerState = .idle
    public private(set) var currentTime: TimeInterval = 0
    public private(set) var duration: TimeInterval?
    public private(set) var bufferedRange: ClosedRange<TimeInterval>?
    public private(set) var selectedAudioIndex: Int?
    public private(set) var selectedSubtitleIndex: Int?
    public private(set) var stats = PlayerStats()
    public var videoView: UIView { view }
    @ObservationIgnored public var collectsStats = false {
        didSet {
            updateStatsLoop()
            if collectsStats && !oldValue { Task { await refreshStats() } }
        }
    }
    @ObservationIgnored public var observesBuffer = false

    private let view = AVPlayerView()
    private let player = AVPlayer()
    private let display = DisplayMatcher()
    /// How a remux opens: through the trimmed master, or (a forced engine) straight at its media playlist.
    private let remuxMode: MasterPlaylistLoader.Mode
    @ObservationIgnored private var playback = EnginePlayback() {
        didSet { if playback.state != state { state = playback.state } }
    }
    @ObservationIgnored private var source: PlaybackSource?
    /// The current item and what was learned about it once it was ready.
    @ObservationIgnored private var opened: Opened?
    @ObservationIgnored private var statusContinuation: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var pendingAudio: TrackChoice?
    @ObservationIgnored private var pendingSubtitle: TrackChoice?
    /// Where the item starts; a seek before the item is ready moves it.
    @ObservationIgnored private var startPosition: TimeInterval = 0
    /// False once the viewer pauses; playback starts only if still true when the item is ready.
    @ObservationIgnored private var wantsPlay = true
    /// The first frame waits for the start seek and the display mode, so `play` was asked for.
    @ObservationIgnored private var started = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var seekGeneration = 0
    @ObservationIgnored private var loadStart: ContinuousClock.Instant?
    @ObservationIgnored private var seekStart: ContinuousClock.Instant?
    @ObservationIgnored private var lastBytes: (count: Int64, at: ContinuousClock.Instant)?
    @ObservationIgnored private var itemObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var itemObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statsTask: Task<Void, Never>?

    private enum TrackChoice { case off, stream(Int) }

    private struct Opened {
        let item: AVPlayerItem
        let variant: NativeSource.Variant
        /// Retained for the item's life: the asset's resource loader holds its delegate weakly.
        let loader: MasterPlaylistLoader?
        var audible: AVMediaSelectionGroup?
        var legible: AVMediaSelectionGroup?
        var video: TrackFormat?
        var audio: TrackFormat?
    }

    /// `forced` opens a remux at its media playlist, past AVPlayer's variant choice; see `MasterPlaylistLoader.Mode`.
    public init(forced: Bool = false) {
        remuxMode = forced ? .mediaPlaylist : .master
        view.playerLayer.player = player
        player.appliesMediaSelectionCriteriaAutomatically = false
        player.actionAtItemEnd = .pause
        observations = [
            player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.timeControlChanged() }
            },
            view.playerLayer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in self?.markFirstFrame() }
            },
        ]
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.timeChanged(time) }
        }
    }

    private func updateStatsLoop() {
        if collectsStats {
            guard statsTask == nil else { return }
            statsTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self else { return }
                    if self.collectsStats {
                        await self.refreshStats()
                    } else {
                        self.statsTask = nil
                        return
                    }
                }
            }
        } else {
            statsTask?.cancel()
            statsTask = nil
        }
    }

    isolated deinit {
        statsTask?.cancel()
        observations.forEach { $0.invalidate() }
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        closeItem()
        display.restore()
    }

    public func load(_ source: PlaybackSource) {
        closeItem()
        self.source = source
        pendingAudio = nil
        pendingSubtitle = nil
        startPosition = source.startPosition
        wantsPlay = true
        currentTime = source.startPosition
        duration = source.runtime
        bufferedRange = nil
        selectedAudioIndex = nil
        selectedSubtitleIndex = nil
        stats = PlayerStats()
        seekStart = nil
        lastBytes = nil
        loadStart = .now
        playback = EnginePlayback(phase: .opening)
        let generation = generation
        // The controller applies remembered tracks right after `load`, in the same turn, and the
        // audio track picks the variant, so the item opens on the next turn.
        Task { [weak self] in await self?.open(generation) }
    }

    public func play() {
        wantsPlay = true
        if started { player.play() }
    }

    public func pause() {
        wantsPlay = false
        player.pause()
    }

    public func seek(to time: TimeInterval) {
        let target = max(0, duration.map { min(time, max(0, $0 - 1)) } ?? time)
        currentTime = target
        guard started, let item = opened?.item else {
            startPosition = target
            return
        }
        seekStart = .now
        stats.seeks += 1
        playback.seeking = true
        playback.ended = false
        seekGeneration += 1
        let seek = seekGeneration
        item.cancelPendingSeeks()
        item.seek(to: CMTime(seconds: target, preferredTimescale: 600)) { [weak self] finished in
            Task { @MainActor [weak self] in self?.seekFinished(seek, finished: finished) }
        }
    }

    public func seek(by offset: TimeInterval) {
        seek(to: currentTime + offset)
    }

    public func selectAudio(_ index: Int?) {
        pendingAudio = index.map(TrackChoice.stream) ?? .off
        applyPendingSelections()
    }

    public func selectSubtitle(_ index: Int?) {
        pendingSubtitle = index.map(TrackChoice.stream) ?? .off
        applyPendingSelections()
    }

    public var supportsTimingOffsets: Bool { false }

    public func apply(_ adjustments: PlaybackAdjustments) {
        let rate = Float(adjustments.speed)
        player.defaultRate = rate
        if player.rate != 0 { player.rate = rate }
        view.playerLayer.videoGravity = switch adjustments.zoom {
        case .fit: .resizeAspect
        case .fill: .resizeAspectFill
        case .stretch: .resize
        }
    }

    public func stop() {
        closeItem()
        source = nil
        pendingAudio = nil
        pendingSubtitle = nil
        loadStart = nil
        seekStart = nil
        currentTime = 0
        duration = nil
        bufferedRange = nil
        selectedAudioIndex = nil
        selectedSubtitleIndex = nil
        stats = PlayerStats()
        playback = EnginePlayback()
        display.restore()
    }

    // MARK: Opening

    private func open(_ generation: Int) async {
        guard generation == self.generation, let source else { return }
        guard let native = source.native else { return fail("the server offers no stream-copy form of this file") }
        let audio: Int? = if case .stream(let index)? = pendingAudio { index } else { (source.audio.first(where: \.isDefault) ?? source.audio.first)?.index }
        guard let variant = native.variant(audio: audio) ?? native.variants.first else { return fail("no native variant") }
        await open(variant, delivery: native.delivery, headers: source.headers, generation: generation)
    }

    /// Opens `variant`, seeks to the start, asks the TV for the video's mode, then plays.
    private func open(_ variant: NativeSource.Variant, delivery: NativeSource.Delivery, headers: [String: String], generation: Int) async {
        let options: [String: Any] = headers.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let loader = delivery == .remux ? MasterPlaylistLoader(headers: headers, mode: remuxMode) : nil
        let asset = AVURLAsset(url: loader == nil ? variant.url : MasterPlaylistLoader.asset(for: variant.url), options: options)
        if let loader { asset.resourceLoader.setDelegate(loader, queue: loader.queue) }
        // Preload asset keys alongside readyToPlay to collapse sequential post-ready awaits.
        let item = AVPlayerItem(asset: asset, automaticallyLoadedAssetKeys: ["tracks", "duration", "preferredDisplayCriteria"])
        // Start with a short buffer (3 s) for instant first frame, then expand to 25 s once playing
        // so 4K Dolby Vision HLS remuxes hold 4–6 segments ahead and never stall on Wi-Fi jitter.
        item.preferredForwardBufferDuration = 3
        opened = Opened(item: item, variant: variant, loader: loader)
        selectedAudioIndex = variant.audioIndex
        watch(item)
        player.replaceCurrentItem(with: item)

        // Wait directly on KVO status transition instead of polling every 20 ms.
        if item.status == .unknown, generation == self.generation {
            await withCheckedContinuation { continuation in
                statusContinuation = continuation
            }
        }
        guard generation == self.generation, item.status == .readyToPlay else { return }
        milestone("ready to play")
        playback.phase = .opened
        if item.duration.isNumeric { duration = item.duration.seconds }

        // Load media selection groups and display criteria concurrently instead of sequentially.
        async let audibleTask = try? asset.loadMediaSelectionGroup(for: .audible)
        async let legibleTask = try? asset.loadMediaSelectionGroup(for: .legible)
        async let criteriaTask = try? asset.load(.preferredDisplayCriteria)
        let (audible, legible, criteria) = await (audibleTask, legibleTask, criteriaTask)
        guard generation == self.generation else { return }
        opened?.audible = audible
        opened?.legible = legible
        applyPendingSelections()

        if startPosition > 0 {
            let target = CMTime(seconds: startPosition, preferredTimescale: 600)
            await withCheckedContinuation { done in item.seek(to: target) { _ in done.resume() } }
            guard generation == self.generation else { return }
        }
        await matchDisplay(criteria)
        guard generation == self.generation else { return }
        started = true
        if wantsPlay { player.play() }
        markFirstFrame()
    }

    private func matchDisplay(_ criteria: AVDisplayCriteria?) async {
        guard let window = view.window, let video = source?.video else { return }
        await display.match(criteria, key: "native \(video.frameRate ?? 0) \(video.range)", in: window)
    }

    /// The first frame of the start position is on screen and playback was asked for.
    private func markFirstFrame() {
        guard playback.phase == .opened, started, view.playerLayer.isReadyForDisplay, let loadStart else { return }
        playback.phase = .loaded
        stats.startupTime = loadStart.duration(to: .now)
        self.loadStart = nil
        // Expand forward buffer once first frame is on screen for stall-free 4K remux playback.
        opened?.item.preferredForwardBufferDuration = 25
        log.notice("first frame \(Self.ms(self.stats.startupTime), privacy: .public) ms after load")
        Task { await loadFormats() }
    }

    /// Switches to the variant that carries another audio track, at the current position.
    private func reopen(with variant: NativeSource.Variant) {
        guard let native = source?.native else { return }
        let subtitle = pendingSubtitle ?? selectedSubtitleIndex.map(TrackChoice.stream)
        let position = currentTime
        closeItem()
        startPosition = position
        pendingSubtitle = subtitle
        loadStart = .now
        playback = EnginePlayback(phase: .opening, paused: playback.paused)
        log.notice("switching to the remux of audio \(variant.audioIndex ?? -1, privacy: .public) at \(position, privacy: .public) s")
        let generation = generation
        Task { [weak self, headers = source?.headers ?? [:]] in
            await self?.open(variant, delivery: native.delivery, headers: headers, generation: generation)
        }
    }

    private func closeItem() {
        generation += 1
        started = false
        let pending = statusContinuation
        statusContinuation = nil
        pending?.resume()
        itemObservations.forEach { $0.invalidate() }
        itemObservations = []
        itemObservers.forEach(NotificationCenter.default.removeObserver)
        itemObservers = []
        player.replaceCurrentItem(with: nil)
        opened = nil
    }

    // MARK: Tracks

    /// A choice made before the item is ready waits here.
    private func applyPendingSelections() {
        guard playback.fileIsOpen, let opened, let native = source?.native else { return }
        if let choice = pendingAudio {
            pendingAudio = nil
            switch choice {
            case .off:
                player.isMuted = true
                selectedAudioIndex = nil
            case .stream(let index):
                player.isMuted = false
                guard let variant = native.variant(audio: index) else {
                    log.error("audio \(index, privacy: .public) has no native variant")
                    return
                }
                if variant.url != opened.variant.url { return reopen(with: variant) }
                if let group = opened.audible, let option = Self.option(in: group, at: native.audioOptions.firstIndex(of: index)) {
                    opened.item.select(option, in: group)
                }
                selectedAudioIndex = index
            }
        }
        if let choice = pendingSubtitle {
            pendingSubtitle = nil
            guard let group = opened.legible else {
                if case .stream(let index) = choice { log.error("no subtitle renditions for subtitle \(index, privacy: .public)") }
                selectedSubtitleIndex = nil
                return
            }
            if group.options.count != native.subtitleOptions.count {
                log.warning("\(group.options.count, privacy: .public) subtitle options for \(native.subtitleOptions.count, privacy: .public) expected")
            }
            switch choice {
            case .off:
                opened.item.select(nil, in: group)
                selectedSubtitleIndex = nil
            case .stream(let index):
                let option = Self.option(in: group, at: native.subtitleOptions.firstIndex(of: index))
                opened.item.select(option, in: group)
                selectedSubtitleIndex = option == nil ? nil : index
            }
        }
    }

    private static func option(in group: AVMediaSelectionGroup, at position: Int?) -> AVMediaSelectionOption? {
        guard let position, group.options.indices.contains(position) else { return nil }
        return group.options[position]
    }

    // MARK: Events

    private func watch(_ item: AVPlayerItem) {
        itemObservations = [
            item.observe(\.status, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in await self?.itemStatusChanged() }
            },
        ]
        let center = NotificationCenter.default
        itemObservers = [
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.playback.ended = true }
            },
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] note in
                let reason = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription ?? "stopped before the end"
                MainActor.assumeIsolated { self?.fail(reason) }
            },
            center.addObserver(forName: AVPlayerItem.newErrorLogEntryNotification, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in await self?.logLastError() }
            },
        ]
    }

    private func itemStatusChanged() async {
        guard let item = opened?.item else { return }
        if item.status != .unknown, let pending = statusContinuation {
            statusContinuation = nil
            pending.resume()
        }
        guard item.status == .failed else { return }
        let logged = await item.errorLog?.events.last
        let error = item.error as NSError?
        let underlying = error?.userInfo[NSUnderlyingErrorKey] as? NSError
        fail([
            error?.localizedDescription, error.map { "\($0.domain) \($0.code)" }, underlying.map { "\($0.domain) \($0.code)" },
            Self.describe(logged),
        ].compactMap { $0 }.joined(separator: "; "))
    }

    private func timeControlChanged() {
        switch player.timeControlStatus {
        case .paused:
            playback.paused = true
            playback.stalled = false
        case .waitingToPlayAtSpecifiedRate:
            playback.paused = false
            playback.stalled = true
        case .playing:
            playback.paused = false
            playback.stalled = false
        @unknown default:
            break
        }
    }

    private func timeChanged(_ time: CMTime) {
        guard started, !playback.seeking, time.isNumeric else { return }
        currentTime = time.seconds
        guard observesBuffer || collectsStats else { return }
        bufferedRange = opened?.item.loadedTimeRanges.lazy.map(\.timeRangeValue)
            .first { $0.start.seconds <= time.seconds && time.seconds <= $0.end.seconds }
            .map { $0.start.seconds...$0.end.seconds }
    }

    private func seekFinished(_ seek: Int, finished: Bool) {
        guard seek == seekGeneration else { return }
        playback.seeking = false
        guard finished, let seekStart else { return }
        stats.lastSeekTime = seekStart.duration(to: .now)
        self.seekStart = nil
        currentTime = player.currentTime().seconds
        log.notice("seek done in \(Self.ms(self.stats.lastSeekTime), privacy: .public) ms")
    }

    private func fail(_ reason: String) {
        guard playback.phase != .idle else { return }
        log.error("native playback failed: \(reason, privacy: .public)")
        playback.phase = .failed(.playbackFailed(reason))
    }

    private func logLastError() async {
        guard let event = await opened?.item.errorLog?.events.last else { return }
        log.warning("AVPlayer error log: \(Self.describe(event) ?? "-", privacy: .public)")
    }

    private func milestone(_ name: String) {
        guard let loadStart else { return }
        log.notice("\(name, privacy: .public) \(Self.ms(loadStart.duration(to: .now)), privacy: .public) ms after load")
    }

    // MARK: Stats

    /// The formats of the tracks AVPlayer is decoding, for the overlay's codec and range rows.
    private func loadFormats() async {
        guard let opened else { return }
        var video: TrackFormat?
        var audio: TrackFormat?
        for track in opened.item.tracks where track.isEnabled {
            guard let asset = track.assetTrack, let description = try? await asset.load(.formatDescriptions).first else { continue }
            switch asset.mediaType {
            case .video: video = video ?? TrackFormat(description)
            case .audio: audio = audio ?? TrackFormat(description)
            default: break
            }
        }
        guard self.opened?.item === opened.item else { return }
        self.opened?.video = video
        self.opened?.audio = audio
        let range = video?.range.map { String(describing: $0) } ?? "-"
        log.notice("decoding \(video?.codec ?? "-", privacy: .public) \(range, privacy: .public) with \(audio?.codec ?? "-", privacy: .public)")
    }

    private func refreshStats() async {
        guard playback.phase == .loaded, let opened else { return }
        if opened.video == nil { await loadFormats() }
        guard let opened = self.opened, playback.phase == .loaded else { return }
        let item = opened.item
        var next = PlayerStats()
        next.startupTime = stats.startupTime
        next.lastSeekTime = stats.lastSeekTime
        next.seeks = stats.seeks
        next.hardwareDecoder = "avfoundation"
        if item.presentationSize.width > 0 {
            next.resolution = .init(width: Int(item.presentationSize.width), height: Int(item.presentationSize.height))
        }
        if let rate = item.tracks.first(where: { $0.assetTrack?.mediaType == .video })?.currentVideoFrameRate, rate > 0 {
            next.fps = Double(rate)
        }
        next.videoCodec = opened.video?.codec ?? source?.video?.codec
        next.dynamicRange = opened.video?.range
        next.colorSpace = opened.video?.colorSpace
        next.audioCodec = opened.audio?.codec
        let events = await item.accessLog?.events ?? []
        if let last = events.last {
            next.videoBitrate = last.averageVideoBitrate > 0 ? Int(last.averageVideoBitrate) : last.indicatedBitrate > 0 ? Int(last.indicatedBitrate) : nil
            next.audioBitrate = last.averageAudioBitrate > 0 ? Int(last.averageAudioBitrate) : nil
        }
        next.droppedFrames = events.reduce(0) { $0 + max(0, $1.numberOfDroppedVideoFrames) }
        // Bytes the item read over the last second, as mpv's cache-speed counts them. The log's
        // observedBitrate is the link's speed while a segment downloads, not what playback uses.
        let bytes = events.reduce(Int64(0)) { $0 + max(0, $1.numberOfBytesTransferred) }
        let now = ContinuousClock.now
        if let lastBytes, bytes >= lastBytes.count {
            next.networkSpeed = Int(Double(bytes - lastBytes.count) / (lastBytes.at.duration(to: now) / .seconds(1)))
        }
        lastBytes = (bytes, now)
        next.bufferSeconds = bufferedRange.map { max(0, $0.upperBound - currentTime) }
        stats = next
    }

    private static func describe(_ event: AVPlayerItemErrorLogEvent?) -> String? {
        guard let event else { return nil }
        return "\(event.errorDomain) \(event.errorStatusCode) \(event.errorComment ?? "")".trimmingCharacters(in: .whitespaces)
    }

    private static func ms(_ d: Duration?) -> Int { d.map { Int(($0 / .milliseconds(1)).rounded()) } ?? -1 }
}

private let log = Logger(subsystem: "ZenPlayer", category: "native")

final class AVPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    init() {
        super.init(frame: .zero)
        backgroundColor = .black
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
#endif
