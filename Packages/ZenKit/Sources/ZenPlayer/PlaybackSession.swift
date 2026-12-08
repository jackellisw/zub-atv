import Foundation
import ZenCore

/// Where a session's progress goes. The app routes server origins to their `MediaServer`
/// and addon origins to the Apple TV's own store.
public protocol PlaybackReporter: Sendable {
    /// `duration` is the engine's, for stores that keep their own runtime (addon progress).
    func report(_ event: PlaybackEvent, for origin: PlaybackOrigin, duration: TimeInterval?) async throws
    /// Sent after `.stopped` when the session counts as watched: past 90%, into the
    /// credits, or moved on to the next episode.
    func markPlayed(_ origin: PlaybackOrigin) async throws
}

/// Everything the player screen needs to play one title and the ones after it.
public struct PlaybackSession: Sendable {
    public var source: PlaybackSource
    public var reporter: any PlaybackReporter
    /// The source to play after the given one, for automatic next episode. Nil for movies;
    /// returning nil means there is nothing after it.
    public var nextUp: (@Sendable (PlaybackSource) async -> PlaybackSource?)?

    public init(source: PlaybackSource, reporter: any PlaybackReporter, nextUp: (@Sendable (PlaybackSource) async -> PlaybackSource?)? = nil) {
        self.source = source; self.reporter = reporter; self.nextUp = nextUp
    }
}

/// How a session ended. After automatic next episode, `source` is the last one played.
public struct PlaybackEnd: Hashable, Sendable {
    public var source: PlaybackSource
    public var position: TimeInterval
    public var watched: Bool
}
