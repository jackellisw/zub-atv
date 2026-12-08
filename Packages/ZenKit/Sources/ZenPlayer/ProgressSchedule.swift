import Foundation
import ZenCore

/// When to tell the server where playback is: started at the first frame, progress every
/// 10 seconds and at once on pause, resume and seek, stopped with the final position.
public struct ProgressSchedule: Hashable, Sendable {
    public static let interval: Duration = .seconds(10)
    /// Past this share of the runtime a title counts as watched (Jellyfin's own default).
    public static let watchedFraction = 0.9

    private var lastReport: ContinuousClock.Instant?
    private var paused = false

    public init() {}

    public var hasStarted: Bool { lastReport != nil }

    /// Called on every tick with the engine's state.
    public mutating func update(_ state: PlayerState, position: TimeInterval, at now: ContinuousClock.Instant) -> PlaybackEvent? {
        guard let lastReport else {
            guard state == .playing else { return nil }
            self.lastReport = now
            return .started(position: position)
        }
        let isPaused = state == .paused
        guard isPaused != paused || lastReport.duration(to: now) >= Self.interval else { return nil }
        paused = isPaused
        self.lastReport = now
        return .progress(position: position, paused: isPaused)
    }

    /// A seek was sent. Reports the target at once.
    public mutating func seeked(to position: TimeInterval, at now: ContinuousClock.Instant) -> PlaybackEvent? {
        guard hasStarted else { return nil }
        lastReport = now
        return .progress(position: position, paused: paused)
    }

    /// Past 90% of the runtime, or into the credits.
    public static func isWatched(position: TimeInterval, duration: TimeInterval?, segments: [MediaSegment]) -> Bool {
        if let outro = segments.first(where: { $0.kind == .outro }), position >= outro.start { return true }
        guard let duration, duration > 0 else { return false }
        return position >= duration * watchedFraction
    }
}
