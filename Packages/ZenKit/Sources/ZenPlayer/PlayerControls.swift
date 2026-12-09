import Foundation

/// A Siri Remote input, as the player screen reads it.
public enum RemoteInput: Hashable, Sendable {
    /// Clicking the touch surface or the clickpad centre.
    case select
    case playPause
    case menu
    /// Pressing down the clickpad's edges. Left and right stay down until `.released`.
    case left, right, up, down
    /// Letting go of left or right.
    case released
    /// Time passing while left or right is held.
    case holdTick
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

/// Left or right held down: a click until `PlayerControls.holdDelay`, then a scrub that speeds up.
public struct Hold: Hashable, Sendable {
    var forward: Bool
    var began: ContinuousClock.Instant
    /// Where the scrub moves from: the playhead, or the paused scrub's target.
    var origin: TimeInterval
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
/// select shows the transport bar and then toggles pause, a click on left or right skips 10
/// seconds while playing and steps the scrub target while paused, holding left or right scrubs
/// faster the longer it is held and seeks once on release, a horizontal swipe scrubs, down
/// moves focus to the bar's buttons, and Menu backs out one layer at a time: a track menu, a
/// scrub, the segment card, the bar, and only then the video.
public struct PlayerControls: Hashable, Sendable {
    public struct Context: Hashable, Sendable {
        public var position: TimeInterval
        public var duration: TimeInterval?
        public var paused: Bool
        /// Skip Intro or Next Episode is on screen, so select and Menu go to it.
        public var cardShowing: Bool
        public var now: ContinuousClock.Instant

        public init(position: TimeInterval, duration: TimeInterval?, paused: Bool, cardShowing: Bool, now: ContinuousClock.Instant) {
            self.position = position; self.duration = duration; self.paused = paused; self.cardShowing = cardShowing; self.now = now
        }
    }

    public static let skipInterval: TimeInterval = 10
    /// Left or right let go sooner than this is a click.
    static let holdDelay: Duration = .milliseconds(400)
    /// A held scrub moves one step this often.
    static let holdStepInterval: Duration = .milliseconds(150)

    public private(set) var mode = ControlsMode.hidden
    /// Left or right is down.
    public private(set) var hold: Hold?

    public init() {}

    public mutating func handle(_ input: RemoteInput, _ context: Context) -> [PlayerCommand] {
        if let hold { return handle(input, holding: hold, context) }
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
                hold = Hold(forward: input == .right, began: context.now, origin: scrub.target)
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
            case .released, .holdTick, .up, .down, .touched:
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
                hold = Hold(forward: input == .right, began: context.now, origin: context.position)
                return []
            case .scrubBegan:
                mode = .scrubbing(Scrub(target: context.position, panBase: context.position, resumeOnCancel: !context.paused))
                return context.paused ? [] : [.pause]
            case .scrubMoved, .released, .holdTick:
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

    /// While left or right is down, only time passing, letting go and Menu count.
    private mutating func handle(_ input: RemoteInput, holding hold: Hold, _ context: Context) -> [PlayerCommand] {
        let held = context.now - hold.began
        switch input {
        case .holdTick:
            return scrub(hold, heldFor: held, context)
        case .released:
            self.hold = nil
            guard held >= Self.holdDelay else { return click(forward: hold.forward, context) }
            let commands = scrub(hold, heldFor: held, context)
            guard case .scrubbing(let scrub) = mode else { return commands }
            mode = .transport
            return commands + [.seek(to: scrub.target), .play]
        case .menu:
            // Menu cancels the scrub the hold started, as it cancels any scrub.
            self.hold = nil
            return handle(.menu, context)
        default:
            return []
        }
    }

    /// Moves the held scrub's target as far as `held` has carried it, pausing as the scrub begins.
    private mutating func scrub(_ hold: Hold, heldFor held: Duration, _ context: Context) -> [PlayerCommand] {
        guard let distance = Self.holdDistance(held) else { return [] }
        let target = clamp(hold.origin + (hold.forward ? distance : -distance), context)
        if case .scrubbing(var scrub) = mode {
            scrub.target = target
            scrub.panBase = target
            mode = .scrubbing(scrub)
            return []
        }
        mode = .scrubbing(Scrub(target: target, panBase: target, resumeOnCancel: !context.paused))
        return context.paused ? [] : [.pause]
    }

    /// Skips 10 seconds while playing, and steps the scrub target while paused.
    private mutating func click(forward: Bool, _ context: Context) -> [PlayerCommand] {
        let step = (forward ? 1 : -1) * Self.skipInterval
        if case .scrubbing(var scrub) = mode {
            scrub.target = clamp(scrub.target + step, context)
            scrub.panBase = scrub.target
            mode = .scrubbing(scrub)
            return []
        }
        if context.paused {
            let target = clamp(context.position + step, context)
            mode = .scrubbing(Scrub(target: target, panBase: target, resumeOnCancel: false))
            return []
        }
        mode = .transport
        return [.skip(by: step)]
    }

    /// How far a scrub has moved once left or right has been held for `held`, or nil while the
    /// press is still a click. From `holdDelay` it steps every `holdStepInterval`: 10 s steps
    /// until 2 s held, 30 s steps until 4 s, then 60 s steps. That is about 67, 200 and 400
    /// seconds of video for each second held.
    static func holdDistance(_ held: Duration) -> TimeInterval? {
        guard held >= holdDelay else { return nil }
        let steps = Int((held - holdDelay) / holdStepInterval) + 1
        return (0..<steps).reduce(0) { distance, step in
            let at = holdDelay + holdStepInterval * step
            return distance + (at < .seconds(2) ? 10 : at < .seconds(4) ? 30 : 60)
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
