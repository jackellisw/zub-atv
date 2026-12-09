#if os(tvOS)
import Libmpv
import Observation
import os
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
    @ObservationIgnored private var loadStart: ContinuousClock.Instant?
    @ObservationIgnored private var seekStart: ContinuousClock.Instant?
    @ObservationIgnored private var statsTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    private enum TrackChoice { case off, stream(Int) }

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
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
                    Unmanaged<EventPump>.fromOpaque(pointer).takeUnretainedValue().engine?.drainEvents()
                }
            }
        }
        mpv.setOption("wid", int64: Int64(Int(bitPattern: Unmanaged.passUnretained(view.layer).toOpaque())))
        for (name, value) in MPVOptions.startup(shaderCache: Self.shaderCache()) where mpv.setOption(name, value) < 0 {
            log.error("mpv option \(name, privacy: .public)=\(value, privacy: .public) rejected")
        }
        mpv.requestLogMessages(minLevel: "info")
        let status = mpv.initialize()
        guard status >= 0 else {
            playback.phase = .failed(.engineUnavailable(MPVHandle.errorString(status)))
            return
        }
        for (name, format) in [
            ("pause", MPV_FORMAT_FLAG), ("paused-for-cache", MPV_FORMAT_FLAG), ("seeking", MPV_FORMAT_FLAG),
            ("eof-reached", MPV_FORMAT_FLAG), ("time-pos", MPV_FORMAT_DOUBLE), ("duration", MPV_FORMAT_DOUBLE),
            ("track-list", MPV_FORMAT_STRING),
        ] {
            mpv.observe(name, format)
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
        statsTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                await self.refreshStats()
            }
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
        guard let mpv else { return }
        self.source = source
        tracks = nil
        pendingAudio = nil
        pendingSubtitle = nil
        currentTime = source.startPosition
        duration = source.runtime
        bufferedRange = nil
        selectedAudioIndex = nil
        selectedSubtitleIndex = nil
        stats = PlayerStats()
        seekStart = nil
        loadStart = .now
        playback = EnginePlayback(phase: .opening)

        mpv.command(["set", "pause", "no"])
        mpv.command(["change-list", "http-header-fields", "clr", ""])
        for (name, value) in source.headers.sorted(by: { $0.key < $1.key }) {
            mpv.command(["change-list", "http-header-fields", "append", "\(name): \(value)"])
        }
        var options = ["aid=auto", "sid=auto"]
        if source.startPosition > 0 { options.append("start=\(source.startPosition)") }
        mpv.command(["loadfile", source.url.absoluteString, "replace", "-1", options.joined(separator: ",")])
    }

    public func play() { mpv?.command(["set", "pause", "no"]) }

    public func pause() { mpv?.command(["set", "pause", "yes"]) }

    public func seek(to time: TimeInterval) {
        seekStart = .now
        stats.seeks += 1
        currentTime = max(0, time)
        mpv?.command(["seek", String(time), "absolute"])
    }

    public func seek(by offset: TimeInterval) {
        seekStart = .now
        stats.seeks += 1
        currentTime = max(0, currentTime + offset)
        mpv?.command(["seek", String(offset), "relative"])
    }

    public func selectAudio(_ index: Int?) {
        pendingAudio = index.map(TrackChoice.stream) ?? .off
        applyPendingSelections()
    }

    public func selectSubtitle(_ index: Int?) {
        pendingSubtitle = index.map(TrackChoice.stream) ?? .off
        applyPendingSelections()
    }

    public func stop() {
        mpv?.command(["stop"])
        source = nil
        tracks = nil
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

    // MARK: Events

    fileprivate func drainEvents() {
        while let event = mpv?.nextEvent() {
            handle(event)
        }
    }

    private func handle(_ event: mpv_event) {
        switch event.event_id {
        case MPV_EVENT_PROPERTY_CHANGE:
            guard let property = event.data?.load(as: mpv_event_property.self) else { return }
            propertyChanged(String(cString: property.name), property.format, property.data)
        case MPV_EVENT_FILE_LOADED:
            guard playback.phase == .opening else { return }
            playback.phase = .opened
            milestone("file loaded")
            if let json = mpv?.string("track-list") { tracksChanged(json) }
            for subtitle in source?.subtitles ?? [] {
                guard let url = subtitle.externalURL else { continue }
                mpv?.command(["sub-add", url.absoluteString, "auto", subtitle.title ?? "", subtitle.language ?? ""])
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

    private func propertyChanged(_ name: String, _ format: mpv_format, _ data: UnsafeMutableRawPointer?) {
        let flag = format == MPV_FORMAT_FLAG && data?.load(as: Int32.self) == 1
        let double = format == MPV_FORMAT_DOUBLE ? data?.load(as: Double.self) : nil
        switch name {
        case "pause": playback.paused = flag
        case "paused-for-cache": playback.stalled = flag
        case "seeking": playback.seeking = flag
        case "eof-reached": playback.ended = flag
        case "time-pos": if let double { currentTime = double }
        case "duration": if let double { duration = double }
        case "track-list":
            guard playback.fileIsOpen, format == MPV_FORMAT_STRING, let json = data?.load(as: UnsafePointer<CChar>?.self) else { return }
            tracksChanged(String(cString: json))
        default: break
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
    private func applyPendingSelections() {
        guard playback.fileIsOpen else { return }
        func value(_ choice: TrackChoice, _ kind: MPVTrackList.Kind) -> String? {
            switch choice {
            case .off: "no"
            case .stream(let index): tracks?.mpvID(forStream: index, kind).map(String.init)
            }
        }
        if let choice = pendingAudio, let id = value(choice, .audio) {
            mpv?.command(["set", "aid", id])
            pendingAudio = nil
        }
        if let choice = pendingSubtitle, let id = value(choice, .sub) {
            mpv?.command(["set", "sid", id])
            pendingSubtitle = nil
        }
    }

    private func matchDisplay() {
        guard let mpv, let window = view.window,
              let video = MPVProperties(values: mpv.strings(MPVProperties.statsNames)).videoTrack else { return }
        Task {
            await display.match(
                DisplayCriteria(for: video), in: window,
                stopVideo: { mpv.command(["set", "vid", "no"]) }, startVideo: { mpv.command(["set", "vid", "auto"]) }
            )
        }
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
        bufferedRange = props.bufferedRange(at: currentTime)
    }

    private static func shaderCache() -> URL {
        let url = URL.cachesDirectory.appending(path: "mpv-shaders", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func ms(_ d: Duration?) -> Int { d.map { Int(($0 / .milliseconds(1)).rounded()) } ?? -1 }
}

private let log = Logger(subsystem: "ZenPlayer", category: "mpv")

/// Carries mpv's wakeup callback to the main actor without keeping the engine alive.
@MainActor
private final class EventPump {
    weak var engine: MPVEngine?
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
