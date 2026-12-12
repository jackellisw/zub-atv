#if os(tvOS)
import Libmpv
import Observation
import os
import Synchronization
import UIKit
import ZenCore

/// Plays any file through libmpv: gpu-next on MoltenVK into a CAMetalLayer, VideoToolbox decode.
@MainActor @Observable
public final class MPVEngine: PlayerEngine {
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
    @ObservationIgnored public var observesBuffer = false {
        didSet {
            updateStatsLoop()
            if observesBuffer && !oldValue && !collectsStats { Task { await refreshBufferOnly() } }
        }
    }

    private let view = MPVVideoView()
    private let mpv: MPVHandle?
    private let pump = EventPump()
    private let display = DisplayMatcher()
    @ObservationIgnored private var playback = EnginePlayback() {
        didSet { if playback.state != state { state = playback.state } }
    }
    @ObservationIgnored private var source: PlaybackSource?
    @ObservationIgnored private var tracks: MPVTrackList?
    @ObservationIgnored private var pendingAudio: TrackChoice?
    @ObservationIgnored private var pendingSubtitle: TrackChoice?
    @ObservationIgnored private var addedSidecars: Set<Int> = []
    @ObservationIgnored private var deferredSidecarsAdded = false
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var rawTime: TimeInterval = 0
    @ObservationIgnored private var loadStart: ContinuousClock.Instant?
    @ObservationIgnored private var seekStart: ContinuousClock.Instant?
    @ObservationIgnored private var statsTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private enum TrackChoice { case off, stream(Int) }

    /// Numeric userdata tags for observed mpv properties so 24–60 Hz property events never
    /// allocate `String(cString: property.name)` on `@MainActor`.
    private enum ObservedProperty: UInt64 {
        case pause = 1
        case pausedForCache = 2
        case seeking = 3
        case eofReached = 4
        case timePos = 5
        case duration = 6
        case trackList = 7
    }

    public init() {
        mpv = MPVHandle()
        guard let mpv else {
            playback.phase = .failed(.engineUnavailable("mpv_create failed"))
            return
        }
        // The pump stays retained while mpv exists; deinit releases it after mpv is destroyed.
        pump.engine = self
        mpv.setWakeup(Unmanaged.passRetained(pump).toOpaque()) { context in
            let address = UInt(bitPattern: context)
            guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
            let pump = Unmanaged<EventPump>.fromOpaque(pointer).takeUnretainedValue()
            // Coalesce wakeups so at most one drain block is queued on the main thread at a time.
            guard pump.trySchedule() else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
                    let pump = Unmanaged<EventPump>.fromOpaque(pointer).takeUnretainedValue()
                    pump.clearScheduled()
                    pump.engine?.drainEvents()
                }
            }
        }
        mpv.setOption("wid", int64: Int64(Int(bitPattern: Unmanaged.passUnretained(view.layer).toOpaque())))
        for (name, value) in MPVOptions.startup(shaderCache: Self.shaderCache()) where mpv.setOption(name, value) < 0 {
            log.error("mpv option \(name, privacy: .public)=\(value, privacy: .public) rejected")
        }
        mpv.requestLogMessages(minLevel: "warn")
        let status = mpv.initialize()
        guard status >= 0 else {
            playback.phase = .failed(.engineUnavailable(MPVHandle.errorString(status)))
            return
        }
        for (name, format, id) in [
            ("pause", MPV_FORMAT_FLAG, ObservedProperty.pause),
            ("paused-for-cache", MPV_FORMAT_FLAG, ObservedProperty.pausedForCache),
            ("seeking", MPV_FORMAT_FLAG, ObservedProperty.seeking),
            ("eof-reached", MPV_FORMAT_FLAG, ObservedProperty.eofReached),
            ("time-pos", MPV_FORMAT_DOUBLE, ObservedProperty.timePos),
            ("duration", MPV_FORMAT_DOUBLE, ObservedProperty.duration),
            ("track-list", MPV_FORMAT_STRING, ObservedProperty.trackList),
        ] {
            mpv.observe(name, format, userdata: id.rawValue)
        }
        // Vulkan freezes the picture after a trip to the background unless video is off meanwhile (MPVKit issue #4).
        observers = [
            NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.pause()
                    self?.mpv?.command(["set", "vid", "no"])
                }
            },
            NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.mpv?.command(["set", "vid", "auto"]) }
            },
        ]
    }

    private func updateStatsLoop() {
        if collectsStats || observesBuffer {
            guard statsTask == nil else { return }
            statsTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self else { return }
                    if self.collectsStats {
                        await self.refreshStats()
                    } else if self.observesBuffer {
                        await self.refreshBufferOnly()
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
        observers.forEach(NotificationCenter.default.removeObserver)
        display.restore()
        guard let mpv else { return }
        let pump = Unmanaged.passUnretained(pump)
        DispatchQueue.global(qos: .utility).async {
            mpv.destroy()
            // Wakeups queued before destroy returned are ahead of this block on the main queue.
            DispatchQueue.main.async { pump.release() }
        }
    }

    public func load(_ source: PlaybackSource) {
        guard mpv != nil else { return }
        loadGeneration += 1
        let generation = loadGeneration
        self.source = source
        tracks = nil
        pendingAudio = nil
        pendingSubtitle = nil
        addedSidecars = []
        deferredSidecarsAdded = false
        rawTime = source.startPosition
        currentTime = source.startPosition
        duration = source.runtime
        bufferedRange = nil
        selectedAudioIndex = nil
        selectedSubtitleIndex = nil
        stats = PlayerStats()
        seekStart = nil
        loadStart = .now
        playback = EnginePlayback(phase: .opening)

        // Defer `loadfile` by one main-actor turn so remembered `selectAudio`/`selectSubtitle`
        // choices made right after `load` are passed straight into `loadfile`, avoiding a
        // redundant audio pipeline setup (~200 ms saved on non-default audio tracks).
        Task { [weak self] in
            self?.open(generation)
        }
    }

    private func open(_ generation: Int) {
        guard generation == loadGeneration, let mpv, let source else { return }
        mpv.command(["set", "pause", "no"])
        mpv.command(["change-list", "http-header-fields", "clr", ""])
        for (name, value) in source.headers.sorted(by: { $0.key < $1.key }) {
            mpv.command(["change-list", "http-header-fields", "append", "\(name): \(value)"])
        }
        var options = [initialAudioOption(for: source), initialSubtitleOption(for: source)]
        if source.startPosition > 0 { options.append("start=\(source.startPosition)") }
        mpv.command(["loadfile", source.url.absoluteString, "replace", "-1", options.joined(separator: ",")])
    }

    private func initialAudioOption(for source: PlaybackSource) -> String {
        switch pendingAudio {
        case .off?:
            return "aid=no"
        case .stream(let index)?:
            if let ordinal = source.audio.firstIndex(where: { $0.index == index }) {
                return "aid=\(ordinal + 1)"
            }
            return "aid=auto"
        case nil:
            return "aid=auto"
        }
    }

    private func initialSubtitleOption(for source: PlaybackSource) -> String {
        switch pendingSubtitle {
        case .off?:
            return "sid=no"
        case .stream(let index)?:
            if let track = source.subtitles.first(where: { $0.index == index }), track.externalURL != nil {
                // External sidecar will be added and selected on FILE_LOADED.
                return "sid=no"
            }
            let embedded = source.subtitles.filter { $0.externalURL == nil }
            if let ordinal = embedded.firstIndex(where: { $0.index == index }) {
                return "sid=\(ordinal + 1)"
            }
            return "sid=auto"
        case nil:
            return "sid=auto"
        }
    }

    public func play() { mpv?.command(["set", "pause", "no"]) }

    public func pause() {
        currentTime = rawTime
        mpv?.command(["set", "pause", "yes"])
    }

    public func seek(to time: TimeInterval) {
        seekStart = .now
        stats.seeks += 1
        let clamped = max(0, time)
        rawTime = clamped
        currentTime = clamped
        mpv?.command(["seek", String(time), "absolute"])
    }

    public func seek(by offset: TimeInterval) {
        seekStart = .now
        stats.seeks += 1
        let clamped = max(0, rawTime + offset)
        rawTime = clamped
        currentTime = clamped
        mpv?.command(["seek", String(offset), "relative"])
    }

    public func selectAudio(_ index: Int?) {
        pendingAudio = index.map(TrackChoice.stream) ?? .off
        applyPendingSelections()
    }

    public func selectSubtitle(_ index: Int?) {
        pendingSubtitle = index.map(TrackChoice.stream) ?? .off
        if case .stream(let idx) = pendingSubtitle, playback.fileIsOpen {
            addSidecarIfNeeded(idx, select: true)
        }
        applyPendingSelections()
    }

    public var supportsTimingOffsets: Bool { true }

    public func apply(_ adjustments: PlaybackAdjustments) {
        let (panscan, aspect) = switch adjustments.zoom {
        case .fit: ("0", "no")
        case .fill: ("1", "no")
        // The screen's shape: Apple TV always outputs 16:9.
        case .stretch: ("0", "16:9")
        }
        for (name, value) in [
            ("speed", String(adjustments.speed)), ("audio-delay", String(adjustments.audioDelay)),
            ("sub-delay", String(adjustments.subtitleDelay)), ("panscan", panscan), ("video-aspect-override", aspect),
        ] {
            mpv?.command(["set", name, value])
        }
    }

    public func stop() {
        loadGeneration += 1
        mpv?.command(["stop"])
        source = nil
        tracks = nil
        pendingAudio = nil
        pendingSubtitle = nil
        addedSidecars = []
        deferredSidecarsAdded = false
        loadStart = nil
        seekStart = nil
        rawTime = 0
        currentTime = 0
        duration = nil
        bufferedRange = nil
        selectedAudioIndex = nil
        selectedSubtitleIndex = nil
        stats = PlayerStats()
        playback = EnginePlayback()
        display.restore()
    }

    // MARK: Events

    fileprivate func drainEvents() {
        while let event = mpv?.nextEvent() {
            handle(event)
        }
    }

    private func handle(_ event: mpv_event) {
        switch event.event_id {
        case MPV_EVENT_PROPERTY_CHANGE:
            guard let property = event.data?.load(as: mpv_event_property.self),
                  let id = ObservedProperty(rawValue: event.reply_userdata) else { return }
            propertyChanged(id, property.format, property.data)
        case MPV_EVENT_FILE_LOADED:
            guard playback.phase == .opening else { return }
            playback.phase = .opened
            milestone("file loaded")
            // Only fetch synchronously if the observed `track-list` event hasn't landed yet.
            if tracks == nil, let json = mpv?.string("track-list") { tracksChanged(json) }
            // Only fetch the selected external subtitle; unused sidecars load on demand when picked
            // in the Subtitles tab so they never stampede HTTP connections during 4K startup.
            if case .stream(let index) = pendingSubtitle {
                addSidecarIfNeeded(index, select: true)
            }
        case MPV_EVENT_VIDEO_RECONFIG:
            milestone("video configured")
            matchDisplay()
        case MPV_EVENT_PLAYBACK_RESTART:
            playbackRestarted()
        case MPV_EVENT_END_FILE:
            guard let end = event.data?.load(as: mpv_event_end_file.self) else { return }
            if end.reason == MPV_END_FILE_REASON_ERROR {
                log.error("playback failed: \(MPVHandle.errorString(end.error), privacy: .public)")
                playback.phase = .failed(.playbackFailed(MPVHandle.errorString(end.error)))
            }
        case MPV_EVENT_COMMAND_REPLY where event.error < 0:
            log.error("mpv command failed: \(MPVHandle.errorString(event.error), privacy: .public)")
        case MPV_EVENT_LOG_MESSAGE:
            guard let message = event.data?.load(as: mpv_event_log_message.self) else { return }
            let text = "[\(String(cString: message.prefix))] \(String(cString: message.text).trimmingCharacters(in: .newlines))"
            if message.log_level.rawValue <= MPV_LOG_LEVEL_WARN.rawValue {
                log.warning("mpv \(text, privacy: .public)")
            } else {
                log.info("mpv \(text, privacy: .public)")
            }
        default:
            break
        }
    }

    private func addSidecarIfNeeded(_ index: Int, select: Bool) {
        guard !addedSidecars.contains(index),
              let subtitle = source?.subtitles.first(where: { $0.index == index }),
              let url = subtitle.externalURL
        else { return }
        addedSidecars.insert(index)
        mpv?.command(["sub-add", url.absoluteString, select ? "select" : "auto", subtitle.title ?? "", subtitle.language ?? ""])
    }

    private func addRemainingSidecars() {
        guard !deferredSidecarsAdded else { return }
        deferredSidecarsAdded = true
        for subtitle in source?.subtitles ?? [] where subtitle.externalURL != nil {
            addSidecarIfNeeded(subtitle.index, select: false)
        }
    }

    private func propertyChanged(_ id: ObservedProperty, _ format: mpv_format, _ data: UnsafeMutableRawPointer?) {
        let flag = format == MPV_FORMAT_FLAG && data?.load(as: Int32.self) == 1
        let double = format == MPV_FORMAT_DOUBLE ? data?.load(as: Double.self) : nil
        switch id {
        case .pause:
            playback.paused = flag
            if flag { currentTime = rawTime }
        case .pausedForCache: playback.stalled = flag
        case .seeking:
            playback.seeking = flag
            if !flag { currentTime = rawTime }
        case .eofReached:
            playback.ended = flag
            if flag { currentTime = rawTime }
        case .timePos:
            if let double {
                rawTime = double
                // Throttle observable updates to ~4 Hz during steady playback to avoid
                // 24-60 Hz SwiftUI redraws while staying exact on seeks and pause.
                if abs(double - currentTime) >= 0.25 || playback.seeking || playback.paused {
                    currentTime = double
                }
            }
        case .duration: if let double { duration = double }
        case .trackList:
            guard playback.fileIsOpen, format == MPV_FORMAT_STRING, let json = data?.load(as: UnsafePointer<CChar>?.self) else { return }
            tracksChanged(String(cString: json))
        }
    }

    private func playbackRestarted() {
        let now = ContinuousClock.now
        if playback.phase == .opened, let loadStart {
            playback.phase = .loaded
            stats.startupTime = loadStart.duration(to: now)
            self.loadStart = nil
            log.notice("first frame \(Self.ms(self.stats.startupTime), privacy: .public) ms after load")
        } else if let seekStart {
            stats.lastSeekTime = seekStart.duration(to: now)
            self.seekStart = nil
            currentTime = rawTime
            log.notice("seek done in \(Self.ms(self.stats.lastSeekTime), privacy: .public) ms")
        }
    }

    private func milestone(_ name: String) {
        guard let loadStart else { return }
        log.notice("\(name, privacy: .public) \(Self.ms(loadStart.duration(to: .now)), privacy: .public) ms after load")
    }

    private func tracksChanged(_ json: String) {
        do {
            tracks = try MPVTrackList(json: json, sidecars: source?.subtitles.filter { $0.externalURL != nil } ?? [])
        } catch {
            log.error("unreadable track-list: \(error, privacy: .public)")
            return
        }
        selectedAudioIndex = tracks?.selectedIndex(.audio)
        selectedSubtitleIndex = tracks?.selectedIndex(.sub)
        applyPendingSelections()
    }

    /// A choice made before mpv has opened the file and listed the track waits here.
    /// Skips sending redundant `set aid`/`set sid` when `loadfile` already opened the right track.
    private func applyPendingSelections() {
        guard playback.fileIsOpen else { return }
        func value(_ choice: TrackChoice, _ kind: MPVTrackList.Kind) -> String? {
            switch choice {
            case .off: "no"
            case .stream(let index): tracks?.mpvID(forStream: index, kind).map(String.init)
            }
        }
        if let choice = pendingAudio {
            let alreadySelected: Bool = switch choice {
            case .off: selectedAudioIndex == nil
            case .stream(let index): selectedAudioIndex == index
            }
            if alreadySelected {
                pendingAudio = nil
            } else if let id = value(choice, .audio) {
                mpv?.command(["set", "aid", id])
                pendingAudio = nil
            }
        }
        if let choice = pendingSubtitle {
            let alreadySelected: Bool = switch choice {
            case .off: selectedSubtitleIndex == nil
            case .stream(let index): selectedSubtitleIndex == index
            }
            if alreadySelected {
                pendingSubtitle = nil
            } else if let id = value(choice, .sub) {
                mpv?.command(["set", "sid", id])
                pendingSubtitle = nil
            }
        }
    }

    private func matchDisplay() {
        guard let mpv, let window = view.window else { return }
        let generation = loadGeneration
        Task { [weak self] in
            let video = await Task.detached(priority: .userInitiated) {
                MPVProperties(values: mpv.strings(MPVProperties.videoNames)).videoTrack
            }.value
            guard let self, self.loadGeneration == generation, let video else { return }
            await self.display.match(
                DisplayCriteria(for: video), in: window,
                stopVideo: { mpv.command(["set", "vid", "no"]) }, startVideo: { mpv.command(["set", "vid", "auto"]) }
            )
        }
    }

    private func refreshBufferOnly() async {
        guard let mpv, playback.phase == .loaded else { return }
        let stateJSON = await Task.detached(priority: .utility) {
            mpv.string("demuxer-cache-state")
        }.value
        guard playback.phase == .loaded, let stateJSON else { return }
        let props = MPVProperties(values: ["demuxer-cache-state": stateJSON])
        bufferedRange = props.bufferedRange(at: rawTime)
    }

    private func refreshStats() async {
        guard let mpv, playback.phase == .loaded else { return }
        let props = await Task.detached(priority: .utility) {
            MPVProperties(values: mpv.strings(MPVProperties.statsNames))
        }.value
        guard playback.phase == .loaded else { return }
        var next = props.stats
        next.startupTime = stats.startupTime
        next.lastSeekTime = stats.lastSeekTime
        next.seeks = stats.seeks
        stats = next
        bufferedRange = props.bufferedRange(at: rawTime)
    }

    private static func shaderCache() -> URL {
        let url = URL.cachesDirectory.appending(path: "mpv-shaders", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func ms(_ d: Duration?) -> Int { d.map { Int(($0 / .milliseconds(1)).rounded()) } ?? -1 }
}

private let log = Logger(subsystem: "ZenPlayer", category: "mpv")

/// Carries mpv's wakeup callback to the main actor without keeping the engine alive,
/// coalescing multiple wakeups into a single main-queue drain.
private final class EventPump: @unchecked Sendable {
    @MainActor weak var engine: MPVEngine?
    private let scheduled = Mutex(false)

    func trySchedule() -> Bool {
        scheduled.withLock { isScheduled in
            if isScheduled { return false }
            isScheduled = true
            return true
        }
    }

    func clearScheduled() {
        scheduled.withLock { $0 = false }
    }
}

/// Backs the view with the CAMetalLayer that MoltenVK presents into.
final class MPVVideoView: UIView {
    override class var layerClass: AnyClass { MPVMetalLayer.self }

    init() {
        super.init(frame: .zero)
        backgroundColor = .black
        (layer as? CAMetalLayer)?.framebufferOnly = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = traitCollection.displayScale
        layer.contentsScale = scale
        (layer as? CAMetalLayer)?.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }
}

/// MoltenVK sets a 1x1 drawable to force a present to finish, which flickers and can stick
/// (mpv PR #13651). Ignoring those writes is the fix MPVKit's demo uses.
final class MPVMetalLayer: CAMetalLayer {
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set { if newValue.width > 1, newValue.height > 1 { super.drawableSize = newValue } }
    }
}
#endif
