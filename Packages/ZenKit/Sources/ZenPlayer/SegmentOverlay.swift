import Foundation
import ZenCore

/// The card over the video that media segments raise: Skip Intro, Skip Recap, Skip Credits,
/// or Next Episode with a countdown. Driven by the play position, so pausing freezes the
/// countdown and seeking out of a segment takes its card away.
public struct SegmentOverlay: Hashable, Sendable {
    public enum Card: Hashable, Sendable {
        /// Select seeks to the segment's end.
        case skip(MediaSegment)
        /// Select starts the next source now; it starts by itself at `deadline` (play position).
        case upNext(deadline: TimeInterval)
    }

    public enum State: Hashable, Sendable {
        case none
        case showing(Card, window: Range<TimeInterval>)
        /// Menu put the card away. It stays away until playback leaves the window.
        case dismissed(window: Range<TimeInterval>)
    }

    /// Credits from an Outro segment count down this long before the next episode starts.
    public static let creditsCountdown: TimeInterval = 10
    /// Without an Outro segment, Next Episode shows this long before the end, counting down to it.
    public static let fallbackLeadIn: TimeInterval = 30

    public private(set) var state = State.none

    public init() {}

    public var card: Card? {
        guard case .showing(let card, _) = state else { return nil }
        return card
    }

    /// Seconds until the next source starts by itself, while Next Episode shows.
    public func countdown(at position: TimeInterval) -> TimeInterval? {
        guard case .upNext(let deadline)? = card else { return nil }
        return max(0, deadline - position)
    }

    /// Moves to the card for `position`. Returns true when the countdown has run out,
    /// which means: start the next source. Allocation-free on every tick.
    @discardableResult
    public mutating func update(position: TimeInterval, duration: TimeInterval?, segments: [MediaSegment], hasNext: Bool) -> Bool {
        let entered = Self.matchingWindow(at: position, duration: duration, segments: segments, hasNext: hasNext)
        switch (state, entered) {
        case (.dismissed(let window), let entered?) where entered.range == window:
            return false
        case (.showing(.upNext(let deadline), let window), let entered?) where entered.range == window && entered.card.isUpNext:
            return position >= deadline
        case (.showing(.skip(let shown), let window), let entered?) where entered.range == window && entered.card == .skip(shown):
            return false
        default:
            break
        }
        switch entered {
        case nil:
            state = .none
        case let (window, .skip(segment))?:
            state = .showing(.skip(segment), window: window)
        case let (window, .upNext(countdown, latest))?:
            // Entering partway (by a seek) still leaves the whole countdown to cancel it.
            state = .showing(.upNext(deadline: min(position + countdown, latest)), window: window)
        }
        return false
    }

    /// Menu on a showing card.
    public mutating func dismiss() {
        guard case .showing(_, let window) = state else { return }
        state = .dismissed(window: window)
    }

    /// The file ended. True when Next Episode was showing, so the next source should start.
    public func shouldAdvanceAtEnd() -> Bool {
        if case .upNext? = card { return true }
        return false
    }

    private enum WindowCard: Hashable {
        case skip(MediaSegment)
        /// Counts down `countdown` seconds from where playback enters, ending no later than `latest`.
        case upNext(countdown: TimeInterval, latest: TimeInterval)

        var isUpNext: Bool {
            if case .upNext = self { return true }
            return false
        }
    }

    /// Finds the window covering `position` without allocating an intermediate array.
    private static func matchingWindow(
        at position: TimeInterval,
        duration: TimeInterval?,
        segments: [MediaSegment],
        hasNext: Bool
    ) -> (range: Range<TimeInterval>, card: WindowCard)? {
        var hasOutro = false
        for segment in segments {
            if segment.kind == .outro { hasOutro = true }
            guard segment.end > segment.start else { continue }
            let range = segment.start..<segment.end
            guard range.contains(position) else { continue }
            switch segment.kind {
            case .intro, .recap:
                return (range, .skip(segment))
            case .outro:
                let card: WindowCard = hasNext ? .upNext(countdown: creditsCountdown, latest: segment.end) : .skip(segment)
                return (range, card)
            case .preview, .commercial:
                continue
            }
        }
        if hasNext, !hasOutro, let duration, duration > fallbackLeadIn {
            let range = (duration - fallbackLeadIn)..<(duration + 1)
            if range.contains(position) {
                return (range, .upNext(countdown: .infinity, latest: duration))
            }
        }
        return nil
    }
}
