import Foundation

/// A Siri Remote input, as the player screen reads it.
public enum RemoteInput: Hashable, Sendable {
    /// Clicking the touch surface or the clickpad centre.
    case select
    case playPause
    case menu
    /// Clicking the clickpad's edges.
    case left, right, up, down
    /// A finger moved on the touch surface.
    case touched
    /// A horizontal pan on the touch surface, as a fraction of its width since the pan began.
    case scrubBegan
    case scrubMoved(Double)
}

/// What the screen shows over the video.
public enum ControlsMode: Hashable, Sendable {
    case hidden
    /// Title, progress, elapsed and remaining time.
    case transport
    /// Paused on the original frame while a preview follows `target`.
    case scrubbing(Scrub)
    /// The transport bar with focus on its Subtitles, Audio and Stats buttons, or in the
    /// track menu one of them opened. Arrows and select go to those through the focus engine.
    case buttons(menu: TrackMenu?)
}

/// A list of tracks opened from the transport bar.
public enum TrackMenu: Hashable, Sendable {
    case subtitles, audio
}

public struct Scrub: Hashable, Sendable {
    public var target: TimeInterval
    /// Where `target` stood when the current pan began.
    var panBase: TimeInterval
    /// Cancelling resumes playback when scrubbing paused it.
    var resumeOnCancel: Bool
}

/// What an input asks of the engine and the segment card.
public enum PlayerCommand: Hashable, Sendable {
    case play
    case pause
    case seek(to: TimeInterval)
    case skip(by: TimeInterval)
    /// Select on Skip Intro or Next Episode.
    case activateCard
    case dismissCard
    case exit
}

/// Maps remote inputs to the controls' mode and to player commands, modelled on Apple's player:
/// select shows the transport bar and then toggles pause, left and right skip 10 seconds while
/// playing and step the scrub target while paused, a horizontal swipe scrubs, down moves focus
/// to the bar's buttons, and Menu backs out one layer at a time: a track menu, a scrub, the
/// segment card, the bar, and only then the video.
public struct PlayerControls: Hashable, Sendable {
    public struct Context: Hashable, Sendable {
        public var position: TimeInterval
        public var duration: TimeInterval?
        public var paused: Bool
        /// Skip Intro or Next Episode is on screen, so select and Menu go to it.
        public var cardShowing: Bool

        public init(position: TimeInterval, duration: TimeInterval?, paused: Bool, cardShowing: Bool) {
            self.position = position; self.duration = duration; self.paused = paused; self.cardShowing = cardShowing
        }
    }

    public static let skipInterval: TimeInterval = 10

    public private(set) var mode = ControlsMode.hidden

    public init() {}

    public mutating func handle(_ input: RemoteInput, _ context: Context) -> [PlayerCommand] {
        switch mode {
        case .buttons(let menu):
            switch input {
            case .menu:
                mode = menu == nil ? .hidden : .buttons(menu: nil)
            case .up where menu == nil:
                mode = .transport
            case .playPause:
                return [context.paused ? .play : .pause]
            default:
                break
            }
            return []

        case .scrubbing(var scrub):
            switch input {
            case .left, .right:
                scrub.target = clamp(scrub.target + (input == .right ? 1 : -1) * Self.skipInterval, context)
                scrub.panBase = scrub.target
            case .scrubBegan:
                scrub.panBase = scrub.target
            case .scrubMoved(let fraction):
                scrub.target = clamp(scrub.panBase + fraction * Self.scrubSpan(context.duration), context)
            case .select, .playPause:
                mode = .transport
                return [.seek(to: scrub.target), .play]
            case .menu:
                mode = .transport
                return scrub.resumeOnCancel ? [.play] : []
            case .up, .down, .touched:
                break
            }
            mode = .scrubbing(scrub)
            return []

        case .hidden, .transport:
            switch input {
            case .select:
                if context.cardShowing { return [.activateCard] }
                if mode == .hidden {
                    mode = .transport
                    return []
                }
                return [context.paused ? .play : .pause]
            case .playPause:
                mode = .transport
                return [context.paused ? .play : .pause]
            case .left, .right:
                let step = (input == .right ? 1 : -1) * Self.skipInterval
                if context.paused {
                    let target = clamp(context.position + step, context)
                    mode = .scrubbing(Scrub(target: target, panBase: target, resumeOnCancel: false))
                    return []
                }
                mode = .transport
                return [.skip(by: step)]
            case .scrubBegan:
                mode = .scrubbing(Scrub(target: context.position, panBase: context.position, resumeOnCancel: !context.paused))
                return context.paused ? [] : [.pause]
            case .scrubMoved:
                return []
            case .touched:
                if mode == .hidden { mode = .transport }
                return []
            case .down:
                mode = .buttons(menu: nil)
                return []
            case .up:
                mode = .hidden
                return []
            case .menu:
                if context.cardShowing { return [.dismissCard] }
                if mode == .hidden { return [.exit] }
                mode = .hidden
                return []
            }
        }
    }

    /// Select on the Subtitles or Audio button.
    public mutating func open(_ menu: TrackMenu) {
        guard case .buttons = mode else { return }
        mode = .buttons(menu: menu)
    }

    /// A track was chosen: back to the button that opened the menu.
    public mutating func closeMenu() {
        guard case .buttons = mode else { return }
        mode = .buttons(menu: nil)
    }

    /// No input for a while during playback.
    public mutating func idle() {
        if mode == .transport { mode = .hidden }
    }

    /// One full swipe across the touch surface: the whole of a short file, ten minutes of a long one.
    static func scrubSpan(_ duration: TimeInterval?) -> TimeInterval {
        min(duration ?? 600, 600)
    }

    private func clamp(_ time: TimeInterval, _ context: Context) -> TimeInterval {
        min(max(0, time), context.duration ?? .greatestFiniteMagnitude)
    }
}
