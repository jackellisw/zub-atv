import Foundation
import ZenCore

/// What a row of the options panel asks the controller to do.
public enum PanelAction: Hashable, Sendable {
    /// A subtitle stream index, or nil for off.
    case subtitle(Int?)
    case audio(Int)
    /// Seek to a chapter's start.
    case chapter(TimeInterval)
    case clickSkipsChapters(Bool)
    case showStats(Bool)
    case speed(Double)
    case zoom(VideoZoom)
    /// Seconds, set outright; a stepper's buttons carry the value one step either way.
    case audioDelay(TimeInterval)
    case subtitleDelay(TimeInterval)
}

/// One row of a panel column.
public struct PanelRow: Hashable, Sendable, Identifiable {
    public enum Control: Hashable, Sendable {
        /// A read-only line, such as a format in Info.
        case info
        /// One of a column's choices; select picks it.
        case choice(PanelAction, selected: Bool)
        /// A chapter card: its start, and whether playback is inside it.
        case chapter(PanelAction, start: TimeInterval, current: Bool)
        /// A value with a button either side that steps it down or up.
        case stepper(value: String, down: PanelAction, up: PanelAction)
    }

    /// Unique within the panel; the screen's accessibility identifier is `player.panel.<id>`.
    public var id: String
    public var title: String
    public var detail: String?
    public var control: Control

    public init(id: String, title: String, detail: String? = nil, control: Control) {
        self.id = id; self.title = title; self.detail = detail; self.control = control
    }

    /// The row focus lands on when the column is entered: the chosen one.
    public var isSelected: Bool {
        switch control {
        case .info, .stepper: false
        case .choice(_, let selected): selected
        case .chapter(_, _, let current): current
        }
    }
}

/// A titled column of rows. Chapters lay out as a row of cards instead.
public struct PanelSection: Hashable, Sendable, Identifiable {
    public var title: String
    public var rows: [PanelRow]
    public var id: String { title }

    public init(title: String, rows: [PanelRow]) {
        self.title = title; self.rows = rows
    }
}

/// The options panel as a table: each tab and its columns. Built from the source and what is
/// playing, so the screen draws it and sends the chosen row's action back, holding no logic.
public struct PlayerPanel: Hashable, Sendable {
    /// What the rows show as chosen.
    public struct State: Hashable, Sendable {
        public var position: TimeInterval
        public var duration: TimeInterval?
        public var audio: Int?
        public var subtitle: Int?
        public var showsStats: Bool
        public var clickSkipsChapters: Bool
        public var adjustments: PlaybackAdjustments
        /// Audio and subtitle delays work only in mpv.
        public var supportsTimingOffsets: Bool
        public var engine: EngineKind?
        /// When playback will end, for Info.
        public var endsAt: Date?

        public init(
            position: TimeInterval, duration: TimeInterval?, audio: Int?, subtitle: Int?, showsStats: Bool, clickSkipsChapters: Bool,
            adjustments: PlaybackAdjustments = PlaybackAdjustments(), supportsTimingOffsets: Bool = false, engine: EngineKind?, endsAt: Date?
        ) {
            self.position = position; self.duration = duration; self.audio = audio; self.subtitle = subtitle; self.showsStats = showsStats
            self.clickSkipsChapters = clickSkipsChapters; self.adjustments = adjustments; self.supportsTimingOffsets = supportsTimingOffsets
            self.engine = engine; self.endsAt = endsAt
        }
    }

    public var tabs: [(tab: PanelTab, sections: [PanelSection])] {
        PanelTab.allCases.compactMap { tab in
            let sections = sections(for: tab).filter { !$0.rows.isEmpty }
            return sections.isEmpty ? nil : (tab, sections)
        }
    }

    /// The tabs available for `source`, without depending on `currentTime` or `stats`, so
    /// `PanelHint` never subscribes `PlayerOverlay` to 4 Hz playback ticks.
    public static func availableTabs(for source: PlaybackSource, supportsTimingOffsets: Bool) -> [PanelTab] {
        var tabs: [PanelTab] = [.info]
        if !source.subtitles.isEmpty || supportsTimingOffsets { tabs.append(.subtitles) }
        if !source.audio.isEmpty || supportsTimingOffsets { tabs.append(.audio) }
        tabs.append(.video)
        if !source.chapters.isEmpty { tabs.append(.chapters) }
        return tabs
    }

    private let source: PlaybackSource
    private let state: State

    public init(source: PlaybackSource, state: State) {
        self.source = source
        self.state = state
    }

    public func sections(for tab: PanelTab) -> [PanelSection] {
        switch tab {
        case .info: info
        case .subtitles: [PanelSection(title: "Subtitles", rows: subtitleRows), timing(subtitles: true)]
        case .audio: [PanelSection(title: "Language", rows: audioRows), timing(subtitles: false)]
        case .video:
            [
                PanelSection(title: "Zoom", rows: zoomRows),
                PanelSection(title: "Speed", rows: speedRows),
                PanelSection(title: "Playback Stats", rows: statsRows),
            ]
        case .chapters: chapters
        }
    }

    private var info: [PanelSection] {
        let playing = [
            PanelRow(id: "info.title", title: source.title, control: .info),
            state.duration.map { PanelRow(id: "info.runtime", title: "Runtime", detail: Clock.format($0), control: .info) },
            state.endsAt.map { PanelRow(id: "info.endsAt", title: "Ends At", detail: Clock.timeOfDay($0), control: .info) },
        ].compactMap { $0 }
        let format = [
            source.video.map { PanelRow(id: "info.video", title: "Video", detail: Self.describe($0), control: .info) },
            source.audio.first { $0.index == state.audio }.map {
                PanelRow(id: "info.audio", title: "Audio", detail: [$0.displayName, $0.displayDetail].joined(separator: " · "), control: .info)
            },
            state.engine.map { PanelRow(id: "info.engine", title: "Player", detail: Self.name($0), control: .info) },
        ].compactMap { $0 }
        return [PanelSection(title: "Now Playing", rows: playing), PanelSection(title: "Format", rows: format)]
    }

    private var subtitleRows: [PanelRow] {
        let shown = source.subtitles.contains { $0.index == state.subtitle } ? state.subtitle : nil
        let off = PanelRow(id: "subtitle.off", title: "Off", control: .choice(.subtitle(nil), selected: shown == nil))
        return [off] + source.subtitles.map { track in
            PanelRow(
                id: "subtitle.\(track.index)", title: track.displayName, detail: track.displayDetail,
                control: .choice(.subtitle(track.index), selected: track.index == shown)
            )
        }
    }

    private var audioRows: [PanelRow] {
        source.audio.map { track in
            PanelRow(
                id: "audio.\(track.index)", title: track.displayName, detail: track.displayDetail,
                control: .choice(.audio(track.index), selected: track.index == state.audio)
            )
        }
    }

    public static let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2]
    /// One press of a delay's stepper: lip sync wants finer steps than subtitles.
    public static let audioDelayStep: TimeInterval = 0.05
    public static let subtitleDelayStep: TimeInterval = 0.1

    /// Audio delay or subtitle offset, for mpv only, and for subtitles only when the file has some.
    private func timing(subtitles: Bool) -> PanelSection {
        guard state.supportsTimingOffsets, subtitles ? !source.subtitles.isEmpty : !source.audio.isEmpty else {
            return PanelSection(title: "Timing", rows: [])
        }
        let row = if subtitles {
            PanelRow(
                id: "subtitleDelay", title: "Offset", detail: "Later shows subtitles later",
                control: Self.stepper(state.adjustments.subtitleDelay, step: Self.subtitleDelayStep, action: PanelAction.subtitleDelay)
            )
        } else {
            PanelRow(
                id: "audioDelay", title: "Delay", detail: "Later plays the sound later",
                control: Self.stepper(state.adjustments.audioDelay, step: Self.audioDelayStep, action: PanelAction.audioDelay)
            )
        }
        return PanelSection(title: "Timing", rows: [row])
    }

    private static func stepper(_ value: TimeInterval, step: TimeInterval, action: (TimeInterval) -> PanelAction) -> PanelRow.Control {
        // Rounded to the step, so repeated presses never drift off it.
        let snap = { (value: TimeInterval) in (value / step).rounded() * step }
        return .stepper(value: delayName(value), down: action(snap(value - step)), up: action(snap(value + step)))
    }

    /// `None`, `+0.25 s`, `−1.5 s`.
    static func delayName(_ delay: TimeInterval) -> String {
        guard abs(delay) >= 0.001 else { return "None" }
        let magnitude = trimmed(abs(delay))
        return "\(delay > 0 ? "+" : "−")\(magnitude) s"
    }

    private var zoomRows: [PanelRow] {
        VideoZoom.allCases.map { zoom in
            let (title, detail) = switch zoom {
            case .fit: ("Fit", "The whole picture")
            case .fill: ("Fill", "No bars, edges cropped")
            case .stretch: ("Stretch", "No bars, reshaped")
            }
            return PanelRow(id: "zoom.\(zoom.rawValue)", title: title, detail: detail, control: .choice(.zoom(zoom), selected: state.adjustments.zoom == zoom))
        }
    }

    private var speedRows: [PanelRow] {
        Self.speeds.map { speed in
            PanelRow(
                id: "speed.\(Self.trimmed(speed))", title: speed == 1 ? "Normal" : "\(Self.trimmed(speed))×",
                control: .choice(.speed(speed), selected: state.adjustments.speed == speed)
            )
        }
    }

    private var statsRows: [PanelRow] {
        [
            PanelRow(id: "stats.off", title: "Off", control: .choice(.showStats(false), selected: !state.showsStats)),
            PanelRow(id: "stats.on", title: "On", detail: "Codec, resolution, HDR, bitrate", control: .choice(.showStats(true), selected: state.showsStats)),
        ]
    }

    private var chapters: [PanelSection] {
        let starts = source.chapters.map(\.start)
        let current = starts.lastIndex { $0 <= state.position }
        let cards = source.chapters.enumerated().map { number, chapter in
            PanelRow(
                id: "chapter.\(number)", title: chapter.name ?? "Chapter \(number + 1)", detail: Clock.format(chapter.start),
                control: .chapter(.chapter(chapter.start), start: chapter.start, current: number == current)
            )
        }
        guard !cards.isEmpty else { return [] }
        let clicks = [
            PanelRow(id: "clicks.time", title: "Skip 10 Seconds", control: .choice(.clickSkipsChapters(false), selected: !state.clickSkipsChapters)),
            PanelRow(id: "clicks.chapters", title: "Skip Chapters", control: .choice(.clickSkipsChapters(true), selected: state.clickSkipsChapters)),
        ]
        return [PanelSection(title: "Left and Right Clicks", rows: clicks), PanelSection(title: "Chapters", rows: cards)]
    }

    /// `1080p · H.264 · HDR10 · 10-bit · 23.976 fps`.
    static func describe(_ video: VideoTrack) -> String {
        [
            Self.resolutionName(width: video.width, height: video.height),
            Codec.videoName(video.codec),
            PlayerStats.name(video.range),
            video.bitDepth.map { "\($0)-bit" },
            video.frameRate.map { "\(Self.trimmed($0)) fps" },
        ].compactMap { $0 }.joined(separator: " · ")
    }

    /// `23.976` or `25`.
    public static func trimmed(_ rate: Double) -> String {
        var text = String(format: "%.3f", rate)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// `4K`, `1080p`, or the size for anything else.
    static func resolutionName(width: Int, height: Int) -> String {
        switch max(width, height * 16 / 9) {
        case 3600...: "4K"
        case 2400..<3600: "1440p"
        case 1800..<2400: "1080p"
        case 1200..<1800: "720p"
        default: "\(width)×\(height)"
        }
    }

    static func name(_ engine: EngineKind) -> String {
        switch engine {
        case .mpv: "mpv"
        case .native: "AVPlayer"
        }
    }
}

/// Times as the player writes them.
public enum Clock {
    /// `4:05`, or `1:04:05` past an hour.
    public static func format(_ time: TimeInterval) -> String {
        let total = Int(max(0, time).rounded(.down))
        let (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }

    /// `9:41 PM`, in the viewer's locale.
    public static func timeOfDay(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// When playback reaches `duration` from `position`, at `speed`, starting `now`.
    public static func endsAt(position: TimeInterval, duration: TimeInterval?, speed: Double = 1, now: Date) -> Date? {
        guard let duration, duration > 0, speed > 0 else { return nil }
        return now.addingTimeInterval(max(0, duration - position) / speed)
    }
}
