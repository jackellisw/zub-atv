import Foundation
import Observation
import ZenCore
#if canImport(UIKit)
import UIKit
#endif

public enum PlayerState: Hashable, Sendable {
    case idle
    /// A file is opening; no frame is on screen yet.
    case loading
    case playing
    case paused
    /// Wants to play but is waiting for data, after a seek or when the cache runs dry.
    case buffering
    /// Reached the end of the file. The last frame stays on screen.
    case ended
    case failed(PlayerError)
}

public enum PlayerError: Error, Hashable, Sendable {
    /// The engine itself could not start.
    case engineUnavailable(String)
    /// The file could not be opened or played. The payload is the engine's reason.
    case playbackFailed(String)
}

/// What the viewer tunes while watching. Speed and timing last for one file; zoom is kept
/// across launches in `PlayerSettings`.
public struct PlaybackAdjustments: Hashable, Sendable {
    public var speed: Double = 1
    /// Seconds; positive plays the audio later.
    public var audioDelay: TimeInterval = 0
    /// Seconds; positive shows subtitles later.
    public var subtitleDelay: TimeInterval = 0
    public var zoom = VideoZoom.fit

    public init(zoom: VideoZoom = .fit) {
        self.zoom = zoom
    }
}

/// How the picture fills the screen.
public enum VideoZoom: String, CaseIterable, Hashable, Codable, Sendable {
    /// The whole picture, with bars where its shape differs from the screen's.
    case fit
    /// No bars: the picture fills the screen and its edges are cropped.
    case fill
    /// No bars and no cropping: the picture is stretched to the screen's shape.
    case stretch
}

/// What the app's player controls talk to. Each engine (mpv now, the native
/// Dolby Vision path later) implements it, and `EngineChooser` picks one per source.
@MainActor
public protocol PlayerEngine: AnyObject, Observable {
    var state: PlayerState { get }
    var currentTime: TimeInterval { get }
    var duration: TimeInterval? { get }
    /// The cached span around the play position, for the scrub bar.
    var bufferedRange: ClosedRange<TimeInterval>? { get }
    /// `AudioTrack.index` of the playing track, nil when audio is off.
    var selectedAudioIndex: Int? { get }
    /// `SubtitleTrack.index` of the shown track, nil when subtitles are off.
    var selectedSubtitleIndex: Int? { get }
    var stats: PlayerStats { get }
    /// Whether the UI currently displays the stats overlay; engines skip heavy polling when false.
    var collectsStats: Bool { get set }
    /// Whether the UI currently displays the transport bar buffer indicator.
    var observesBuffer: Bool { get set }
    /// Whether `apply` honours audio and subtitle delays. AVPlayer has no way to shift either.
    var supportsTimingOffsets: Bool { get }

    func load(_ source: PlaybackSource)
    func play()
    func pause()
    func seek(to time: TimeInterval)
    func seek(by offset: TimeInterval)
    func selectAudio(_ index: Int?)
    func selectSubtitle(_ index: Int?)
    /// Takes effect at once, and holds for the files loaded after.
    func apply(_ adjustments: PlaybackAdjustments)
    func stop()

    #if canImport(UIKit)
    /// The surface the engine draws into. Embed it full screen behind the controls.
    var videoView: UIView { get }
    #endif
}

extension PlayerEngine {
    public var collectsStats: Bool {
        get { false }
        set {}
    }

    public var observesBuffer: Bool {
        get { false }
        set {}
    }
}
