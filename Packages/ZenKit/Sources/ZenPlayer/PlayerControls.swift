import Foundation

/// A Siri Remote input, as the player screen reads it.
public enum RemoteInput: Hashable, Sendable {
    /// Clicking the touch surface or the clickpad centre.
    case select
    case playPause
    case menu
    /// Pressing down the clickpad's edges. Left and right stay down until `.released`.
    case left, right, up, down
    /// Letting go of select, left or right.
    case released
    /// Time passing while select, left or right is held.
    case holdTick
    /// A finger moved on the touch surface.
    case touched
    /// A horizontal pan on the touch surface, as a fraction of its width since the pan began.
    case scrubBegan
    case scrubMoved(Double)
}

/// What the screen shows over the video. Infuse's player is the model: nothing at rest, the
/// scrubber on a click, and an options panel swiped down from the top.
public enum ControlsMode: Hashable, Sendable {
    case hidden
    /// Title, progress with chapter marks, elapsed and remaining time, and when playback ends.
    case scrubber
    /// Paused on the original frame while a preview follows `target`.
    case scrubbing(Scrub)
    /// The options panel, open on `tab`. Arrows and select go to its tabs and rows through the focus engine.
    case panel(PanelTab)
}

/// The options panel's tabs, in the order they sit across its top.
public enum PanelTab: String, CaseIterable, Hashable, Sendable {
    case info, subtitles, audio, video, chapters
}

public struct Scrub: Hashable, Sendable {
    public var target: TimeInterval
    /// Where `target` stood when the current pan began.
    var panBase: TimeInterval
    /// Cancelling resumes playback when scrubbing paused it.
    var resumeOnCancel: Bool
}

/// A button held down: a click until `PlayerControls.holdDelay`. Then left or right scrubs,
/// faster the longer it is held, and select plays at double speed until it is let go.
public struct Hold: Hashable, Sendable {
    public enum Button: Hashable, Sendable { case select, left, right }

    var button: Button
    var began: ContinuousClock.Instant
    /// Where a scrub moves from: the playhead, or the paused scrub's target.
    var origin: TimeInterval
    /// Select is playing at double speed.
    var fast = false

    var forward: Bool { button == .right }
}

/// What an input asks of the engine and the segment card.
public enum PlayerCommand: Hashable, Sendable {
    case play
    case pause
    case seek(to: TimeInterval)
    case skip(by: TimeInterval)
    /// Select held: play at double speed until it is let go.
    case doubleSpeed(Bool)
    /// Select on Skip Intro or Next Episode.
    case activateCard
    case dismissCard
    case exit
}

/// Maps remote inputs to the controls' mode and to player commands, modelled on Infuse's player:
/// select toggles pause and shows the scrubber, holding select plays at double speed, a click on left or right skips 10 seconds (or a
/// chapter) while playing and steps the scrub target while paused, holding left or right scrubs
/// faster the longer it is held and seeks once on release, a horizontal swipe scrubs, down opens
/// the options panel, and Menu backs out one layer at a time: the panel, a scrub, the segment
/// card, the scrubber, and only then the video.
public struct PlayerControls: Hashable, Sendable {
    public struct Context: Hashable, Sendable {
        public var position: TimeInterval
        public var duration: TimeInterval?
        public var paused: Bool
        /// Skip Intro or Next Episode is on screen, so select and Menu go to it.
        public var cardShowing: Bool
        /// Chapter starts that left and right clicks jump between. Empty: clicks skip `skipInterval`.
        public var clickStops: [TimeInterval]
        public var now: ContinuousClock.Instant

        public init(
            position: TimeInterval, duration: TimeInterval?, paused: Bool, cardShowing: Bool, clickStops: [TimeInterval] = [],
            now: ContinuousClock.Instant
        ) {
            self.position = position; self.duration = duration; self.paused = paused; self.cardShowing = cardShowing
            self.clickStops = clickStops; self.now = now
        }
    }

    public static let skipInterval: TimeInterval = 10
    /// A click back from less than this far into a chapter goes to the chapter before.
    static let chapterRestartGrace: TimeInterval = 3
    /// Left or right let go sooner than this is a click.
    static let holdDelay: Duration = .milliseconds(400)
    /// A held scrub moves one step this often.
    static let holdStepInterval: Duration = .milliseconds(150)

    public private(set) var mode = ControlsMode.hidden
    /// Select, left or right is down.
    public private(set) var hold: Hold?

    /// Select is held and playback runs at double speed.
    public var isDoubleSpeed: Bool { hold?.fast == true }
    /// The tab the panel opens on: the one last shown.
    private var lastTab = PanelTab.info

    public init() {}

    public mutating func handle(_ input: RemoteInput, _ context: Context) -> [PlayerCommand] {
        if let hold { return handle(input, holding: hold, context) }
        switch mode {
        case .panel:
            switch input {
            // Up arrives only from the panel's tab row, which has nothing above it.
            case .menu, .up:
                mode = .hidden
            case .playPause:
                return [context.paused ? .play : .pause]
            default:
                break
            }
            return []

        case .scrubbing(var scrub):
            switch input {
            case .left, .right:
                hold = Hold(button: input == .right ? .right : .left, began: context.now, origin: scrub.target)
            case .scrubBegan:
                scrub.panBase = scrub.target
            case .scrubMoved(let fraction):
                scrub.target = clamp(scrub.panBase + fraction * Self.scrubSpan(context.duration), context)
            case .select, .playPause:
                mode = .scrubber
                return [.seek(to: scrub.target), .play]
            case .menu:
                mode = .scrubber
                return scrub.resumeOnCancel ? [.play] : []
            case .released, .holdTick, .up, .down, .touched:
                break
            }
            mode = .scrubbing(scrub)
            return []

        case .hidden, .scrubber:
            switch input {
            case .select:
                hold = Hold(button: .select, began: context.now, origin: context.position)
                return []
            case .playPause:
                mode = .scrubber
                return [context.paused ? .play : .pause]
            case .left, .right:
                hold = Hold(button: input == .right ? .right : .left, began: context.now, origin: context.position)
                return []
            case .scrubBegan:
                mode = .scrubbing(Scrub(target: context.position, panBase: context.position, resumeOnCancel: !context.paused))
                return context.paused ? [] : [.pause]
            case .scrubMoved, .released, .holdTick:
                return []
            case .touched:
                if mode == .hidden { mode = .scrubber }
                return []
            case .down:
                mode = .panel(lastTab)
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

    /// While a button is down, only time passing, letting go and Menu count.
    private mutating func handle(_ input: RemoteInput, holding hold: Hold, _ context: Context) -> [PlayerCommand] {
        let held = context.now - hold.began
        if hold.button == .select { return handle(input, holdingSelect: hold, heldFor: held, context) }
        switch input {
        case .holdTick:
            return scrub(hold, heldFor: held, context)
        case .released:
            self.hold = nil
            guard held >= Self.holdDelay else { return click(forward: hold.forward, context) }
            let commands = scrub(hold, heldFor: held, context)
            guard case .scrubbing(let scrub) = mode else { return commands }
            mode = .scrubber
            return commands + [.seek(to: scrub.target), .play]
        case .menu:
            // Menu cancels the scrub the hold started, as it cancels any scrub.
            self.hold = nil
            return handle(.menu, context)
        default:
            return []
        }
    }

    /// Select acts when let go: a click toggles pause (or takes the segment card), and a hold
    /// while playing runs at double speed until then.
    private mutating func handle(_ input: RemoteInput, holdingSelect hold: Hold, heldFor held: Duration, _ context: Context) -> [PlayerCommand] {
        switch input {
        case .holdTick where !hold.fast && held >= Self.holdDelay && !context.paused && !context.cardShowing:
            self.hold?.fast = true
            return [.doubleSpeed(true)]
        case .released:
            self.hold = nil
            if hold.fast { return [.doubleSpeed(false)] }
            if context.cardShowing { return [.activateCard] }
            mode = .scrubber
            return [context.paused ? .play : .pause]
        case .menu:
            self.hold = nil
            return (hold.fast ? [.doubleSpeed(false)] : []) + handle(.menu, context)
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

    /// Skips while playing, and steps the scrub target while paused: 10 seconds, or to the next
    /// or previous chapter when clicks follow chapters.
    private mutating func click(forward: Bool, _ context: Context) -> [PlayerCommand] {
        if case .scrubbing(var scrub) = mode {
            scrub.target = step(from: scrub.target, forward: forward, context)
            scrub.panBase = scrub.target
            mode = .scrubbing(scrub)
            return []
        }
        let target = step(from: context.position, forward: forward, context)
        if context.paused {
            mode = .scrubbing(Scrub(target: target, panBase: target, resumeOnCancel: false))
            return []
        }
        mode = .scrubber
        if context.clickStops.isEmpty { return [.skip(by: forward ? Self.skipInterval : -Self.skipInterval)] }
        return target == context.position ? [] : [.seek(to: target)]
    }

    /// Where a click moves `time`: 10 seconds on or back, or to a chapter start. Back from early
    /// in a chapter goes to the chapter before, as a CD player's previous track does.
    private func step(from time: TimeInterval, forward: Bool, _ context: Context) -> TimeInterval {
        let stops = context.clickStops
        guard !stops.isEmpty else { return clamp(time + (forward ? Self.skipInterval : -Self.skipInterval), context) }
        if forward { return stops.first { $0 > time + 0.5 } ?? time }
        return stops.last { $0 <= time - Self.chapterRestartGrace } ?? 0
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

    /// Focus moved to another tab of the open panel.
    public mutating func show(_ tab: PanelTab) {
        guard case .panel = mode else { return }
        mode = .panel(tab)
        lastTab = tab
    }

    /// A chapter was chosen: the panel gives way to the scrubber, which shows where playback went.
    public mutating func leavePanel() {
        if case .panel = mode { mode = .scrubber }
    }

    /// No input for a while during playback.
    public mutating func idle() {
        if mode == .scrubber { mode = .hidden }
    }

    /// One full swipe across the touch surface: the whole of a short file, ten minutes of a long one.
    static func scrubSpan(_ duration: TimeInterval?) -> TimeInterval {
        min(duration ?? 600, 600)
    }

    private func clamp(_ time: TimeInterval, _ context: Context) -> TimeInterval {
        min(max(0, time), context.duration ?? .greatestFiniteMagnitude)
    }
}
