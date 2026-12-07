import Foundation
import ZenCore

public enum SyncState: Sendable {
    case idle
    case syncing(SyncProgress)
    case failed(any Error)
}

public struct SyncProgress: Sendable, Equatable {
    /// The library being synced, or nil while listing libraries.
    public var library: String?
    /// Items written so far in this run.
    public var itemsSynced: Int

    public init(library: String?, itemsSynced: Int) {
        self.library = library
        self.itemsSynced = itemsSynced
    }
}

/// Brings a `LibraryStore` up to date with a server: a full pull the first
/// time a library syncs, then a fingerprint sweep every run. Every step reads
/// what is stored now, so a run that stops anywhere and a later rerun leave the
/// same table as one clean run.
public actor LibrarySync {
    private let server: any MediaServer
    private let store: LibraryStore
    public private(set) var state: SyncState = .idle { didSet { for c in watchers.values { c.yield(state) } } }
    private var watchers: [UUID: AsyncStream<SyncState>.Continuation] = [:]
    private var running: Task<Void, Error>?

    public init(server: any MediaServer, store: LibraryStore) {
        self.server = server
        self.store = store
    }

    /// The current state, then every change.
    public func states() -> AsyncStream<SyncState> {
        let (stream, continuation) = AsyncStream<SyncState>.makeStream()
        let id = UUID()
        watchers[id] = continuation
        continuation.yield(state)
        continuation.onTermination = { _ in Task { await self.unwatch(id) } }
        return stream
    }

    private func unwatch(_ id: UUID) { watchers[id] = nil }

    /// Runs one sync, or joins the one already running.
    public func sync() async throws {
        if let running { return try await running.value }
        let run = Task { try await perform() }
        running = run
        defer { running = nil }
        do {
            try await run.value
            state = .idle
        } catch {
            state = .failed(error)
            throw error
        }
    }

    /// How many full rows to ask for per `items(_:)` call during a sweep.
    static let fetchBatch = 100

    private func perform() async throws {
        var synced = 0
        func report(_ library: Library?) { state = .syncing(SyncProgress(library: library?.name, itemsSynced: synced)) }
        report(nil)
        let libraries = try await server.libraries()
        try await store.removeLibraries(notIn: libraries.map(\.id))

        for library in libraries {
            report(library)
            // Never finished a full pull: page through everything. Pages an
            // interrupted pull already wrote are overwritten in place.
            if try store.fetch(.lastSynced(library.id)) == nil {
                for try await page in server.allItems(in: library) {
                    try await store.upsert(page.map { $0.in(library) })
                    synced += page.count
                    report(library)
                }
            }

            // The sweep diffs the server's fingerprints against what is stored
            // now, so it also repairs anything a pull or an earlier sweep missed.
            let remote = try await server.fingerprints(in: library)
            let local = try store.fingerprints(in: library.id)
            let remoteIDs = Set(remote.map(\.id))
            var stale: [ItemID] = [], userData: [ItemID: UserData] = [:]
            for fingerprint in remote {
                guard let stored = local[fingerprint.id], stored.etag == fingerprint.etag else {
                    stale.append(fingerprint.id)
                    continue
                }
                if stored.userData != fingerprint.userData { userData[fingerprint.id] = fingerprint.userData }
            }
            try await store.reconcile(removing: local.keys.filter { !remoteIDs.contains($0) }, userData: userData)
            synced += userData.count
            report(library)

            for start in stride(from: 0, to: stale.count, by: Self.fetchBatch) {
                let items = try await server.items(Array(stale[start..<min(start + Self.fetchBatch, stale.count)]))
                try await store.upsert(items.map { $0.in(library) })
                synced += items.count
                report(library)
            }
            try await store.markSynced(library.id, at: Date())
        }
    }
}

private extension MediaItem {
    /// The row as filed under the library the server listed it in, which is
    /// what the sweep diffs by, whatever the client filled in.
    func `in`(_ library: Library) -> MediaItem {
        var item = self
        item.library = library.id
        return item
    }
}
