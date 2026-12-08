import AddonKit
import Foundation
import ZenCore
import ZenPlayer

/// Sends a session's progress where its origin says: server items to their media server,
/// addon streams to the Apple TV's own progress store.
struct PlaybackRouter: PlaybackReporter {
    let server: (any MediaServer)?
    let addonProgress: AddonProgressStore
    /// Runs after addon progress is saved. The player reports on its own queue, after the
    /// screen has closed, so this is how a title page knows to read its resume point again.
    var saved: @Sendable () -> Void = {}

    func report(_ event: PlaybackEvent, for origin: PlaybackOrigin, duration: TimeInterval?) async throws {
        switch origin {
        case .server:
            try await server?.report(event, for: origin)
        case .addon(_, let contentID):
            guard let content = ContentID(stremioID: contentID) else { return }
            switch event {
            case .started: break
            case .progress(let position, _), .stopped(let position):
                addonProgress.record(position: position, duration: duration ?? 0, for: content)
                saved()
            }
        }
    }

    func markPlayed(_ origin: PlaybackOrigin) async throws {
        switch origin {
        case .server(let item, _, _):
            try await server?.setPlayed(true, item: item)
        case .addon(_, let contentID):
            guard let content = ContentID(stremioID: contentID) else { return }
            addonProgress.setWatched(true, for: content)
            saved()
        }
    }
}
