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
    /// which means: start the next source.
    @discardableResult
    public mutating func update(position: TimeInterval, duration: TimeInterval?, segments: [MediaSegment], hasNext: Bool) -> Bool {
        let entered = Self.windows(duration: duration, segments: segments, hasNext: hasNext).first { $0.range.contains(position) }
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

    /// Where each card shows. Intro and recap get a skip card. The outro gets Next Episode when
    /// there is a next source and Skip Credits when there is not; with no outro, Next Episode
    /// shows for the last 30 seconds and counts down to the end.
    private static func windows(duration: TimeInterval?, segments: [MediaSegment], hasNext: Bool) -> [(range: Range<TimeInterval>, card: WindowCard)] {
        var windows: [(range: Range<TimeInterval>, card: WindowCard)] = []
        for segment in segments where segment.end > segment.start {
            switch segment.kind {
            case .intro, .recap:
                windows.append((segment.start..<segment.end, .skip(segment)))
            case .outro:
                let card: WindowCard = hasNext ? .upNext(countdown: creditsCountdown, latest: segment.end) : .skip(segment)
                windows.append((segment.start..<segment.end, card))
            case .preview, .commercial:
                break
            }
        }
        if hasNext, !segments.contains(where: { $0.kind == .outro }), let duration, duration > fallbackLeadIn {
            // Half-open, so the window reaches the last frame mpv reports before `duration`.
            windows.append(((duration - fallbackLeadIn)..<(duration + 1), .upNext(countdown: .infinity, latest: duration)))
        }
        return windows
    }
}
