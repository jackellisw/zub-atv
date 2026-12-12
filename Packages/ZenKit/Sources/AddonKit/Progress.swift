import Foundation
import Synchronization

/// Watch progress for a title played from an addon. It lives on the Apple TV only.
public struct AddonProgress: Hashable, Codable, Sendable {
    /// Seconds. Zero once watched.
    public var position: TimeInterval
    /// Seconds.
    public var duration: TimeInterval
    public var updated: Date
    public var watched: Bool

    public init(position: TimeInterval, duration: TimeInterval, updated: Date, watched: Bool) {
        self.position = position; self.duration = duration; self.updated = updated; self.watched = watched
    }

    public var isInProgress: Bool { position > 0 }

    /// One-letter keys: tvOS guarantees only about 500 KB of UserDefaults.
    private enum CodingKeys: String, CodingKey {
        case position = "p", duration = "d", updated = "u", watched = "w"
    }
}

/// Where the store keeps its bytes: `UserDefaults` in the app, a dictionary in tests.
public protocol KeyValueStore: Sendable {
    func data(forKey key: String) -> Data?
    func setData(_ data: Data, forKey key: String)
}

extension UserDefaults: KeyValueStore {
    public func setData(_ data: Data, forKey key: String) { set(data, forKey: key) }
}

/// Addon watch progress keyed by title, saved as one small blob. Keeps the `limit`
/// most recently updated titles and forgets older ones, so it never outgrows the store.
public final class AddonProgressStore: Sendable {
    /// Jellyfin's default: past 90% of the runtime counts as watched.
    public static let watchedFraction = 0.9

    private let backing: any KeyValueStore
    private let key: String
    private let limit: Int
    private let entries: Mutex<[ContentID: AddonProgress]>

    public init(backing: any KeyValueStore, key: String = "addonProgress", limit: Int = 500) {
        self.backing = backing; self.key = key; self.limit = limit
        let saved = backing.data(forKey: key).flatMap { try? JSONDecoder().decode([ContentID: AddonProgress].self, from: $0) }
        entries = Mutex(saved ?? [:])
    }

    public func progress(for content: ContentID) -> AddonProgress? {
        entries.withLock { $0[content] }
    }

    /// Every saved title, most recently updated first (for a Continue Watching row).
    public var recent: [(content: ContentID, progress: AddonProgress)] {
        entries.withLock { $0.map { ($0.key, $0.value) } }.sorted { $0.progress.updated > $1.progress.updated }
    }

    /// Saves the player's position. Reaching `watchedFraction` of the duration marks the title
    /// watched and clears the position. Rewatching keeps it watched while saving the new position.
    public func record(position: TimeInterval, duration: TimeInterval, for content: ContentID, at date: Date = .now) {
        update(content) { entry in
            let finished = duration > 0 && position >= duration * Self.watchedFraction
            entry = AddonProgress(
                position: finished ? 0 : position, duration: duration, updated: date,
                watched: finished || (entry?.watched ?? false)
            )
        }
    }

    public func setWatched(_ watched: Bool, for content: ContentID, at date: Date = .now) {
        update(content) { entry in
            entry = AddonProgress(position: 0, duration: entry?.duration ?? 0, updated: date, watched: watched)
        }
    }

    private func update(_ content: ContentID, _ change: (inout AddonProgress?) -> Void) {
        // Release the lock before JSON encoding and UserDefaults persistence.
        let snapshot: [ContentID: AddonProgress] = entries.withLock { entries in
            change(&entries[content])
            if entries.count > limit {
                let oldest = entries.sorted { $0.value.updated > $1.value.updated }.dropFirst(limit).map(\.key)
                for id in oldest { entries[id] = nil }
            }
            return entries
        }
        if let data = try? JSONEncoder().encode(snapshot) { backing.setData(data, forKey: key) }
    }
}
