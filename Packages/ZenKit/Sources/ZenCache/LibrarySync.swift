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

    /// Cancels any sync currently running (for example, when a session closes).
    public func cancel() {
        running?.cancel()
        running = nil
    }

    /// Runs one sync, or joins the one already running.
    public func sync() async throws {
        if let running { return try await running.value }
        let run = Task { try await perform() }
        running = run
        defer { running = nil }
        do {
            try await withTaskCancellationHandler {
                try await run.value
            } onCancel: {
                run.cancel()
            }
            state = .idle
        } catch {
            state = .failed(error)
            throw error
        }
    }

    /// How many full rows to ask for per `items(_:)` call during a sweep.
    static let fetchBatch = 100
    /// Maximum concurrent `items(_:)` batch fetches during a sweep.
    private static let maxConcurrentBatches = 4

    private var syncedCount = 0

    private func report(_ library: Library?, added: Int = 0) {
        syncedCount += added
        state = .syncing(SyncProgress(library: library?.name, itemsSynced: syncedCount))
    }

    private func perform() async throws {
        syncedCount = 0
        report(nil)
        let store = store
        let libraries = try await server.libraries()
        let storedLibraries = try? await Task.detached(priority: .userInitiated) { try store.fetch(.libraries) }.value
        if storedLibraries != libraries {
            try await store.setLibraries(libraries)
        }

        // Sync libraries concurrently so Movies and Shows overlap network & SQLite work.
        let didFullPull = try await withThrowingTaskGroup(of: Bool.self) { group in
            for library in libraries {
                group.addTask {
                    try await self.syncLibrary(library)
                }
            }
            var fullPull = false
            for try await pulled in group {
                if pulled { fullPull = true }
            }
            return fullPull
        }
        if didFullPull {
            await store.optimize()
        }
    }

    /// Returns true if a full initial pull ran for `library`.
    private func syncLibrary(_ library: Library) async throws -> Bool {
        report(library)
        let server = server
        let store = store

        // Run blocking SQLite reads off the actor executor so concurrent libraries truly run in parallel.
        let (lastSynced, hadPrevious) = try await Task.detached(priority: .userInitiated) {
            let synced = try store.fetch(.lastSynced(library.id))
            let hasAny = synced == nil ? try store.hasItems(in: library.id) : true
            return (synced, hasAny)
        }.value

        // Never finished a full pull: page through everything, pipelining the next network
        // page while SQLite writes the current one.
        if lastSynced == nil {
            var pulledIDs = Set<ItemID>()
            var pendingWrite: Task<Void, Error>?
            do {
                for try await page in server.allItems(in: library) {
                    guard !page.isEmpty else { continue }
                    let mapped = page.allSatisfy { $0.library == library.id } ? page : page.map { $0.in(library) }
                    if hadPrevious {
                        pulledIDs.reserveCapacity(pulledIDs.count + mapped.count)
                        for item in mapped { pulledIDs.insert(item.id) }
                    }
                    // Wait for the previous page's write before starting the next write so
                    // writes stay serialized while the server streams the upcoming page.
                    try await pendingWrite?.value
                    let count = mapped.count
                    pendingWrite = Task { try await store.upsert(mapped) }
                    report(library, added: count)
                }
                try await pendingWrite?.value
            } catch {
                pendingWrite?.cancel()
                throw error
            }
            if hadPrevious {
                try await store.prune(in: library.id, keeping: pulledIDs)
            }
            try await store.markSynced(library.id, at: Date())
            return true
        }

        // Incremental sweep: fetch remote fingerprints while reading local fingerprints off-actor in parallel.
        async let remoteTask = server.fingerprints(in: library)
        let local = try await Task.detached(priority: .userInitiated) {
            try store.fingerprints(in: library.id)
        }.value
        let remote = try await remoteTask

        // Diff off-actor so large libraries never block the actor executor.
        let (stale, userData, removed) = await Task.detached(priority: .userInitiated) {
            var remoteIDs = Set<ItemID>(minimumCapacity: remote.count)
            var stale: [ItemID] = []
            var userData: [ItemID: UserData] = [:]
            for fingerprint in remote {
                remoteIDs.insert(fingerprint.id)
                guard let stored = local[fingerprint.id], stored.etag == fingerprint.etag else {
                    stale.append(fingerprint.id)
                    continue
                }
                if stored.userData != fingerprint.userData { userData[fingerprint.id] = fingerprint.userData }
            }
            var removed: [ItemID] = []
            for id in local.keys where !remoteIDs.contains(id) {
                removed.append(id)
            }
            return (stale, userData, removed)
        }.value

        if !removed.isEmpty || !userData.isEmpty {
            try await store.reconcile(removing: removed, userData: userData)
            if !userData.isEmpty { report(library, added: userData.count) }
        }

        if !stale.isEmpty {
            let batches = stride(from: 0, to: stale.count, by: Self.fetchBatch).map { start in
                Array(stale[start..<min(start + Self.fetchBatch, stale.count)])
            }
            var pendingUpsert: [MediaItem] = []
            pendingUpsert.reserveCapacity(min(stale.count, Self.fetchBatch * 4))
            try await withThrowingTaskGroup(of: [MediaItem].self) { group in
                var nextBatch = 0
                let initial = min(Self.maxConcurrentBatches, batches.count)
                for _ in 0..<initial {
                    let ids = batches[nextBatch]
                    nextBatch += 1
                    group.addTask { try await server.items(ids) }
                }
                while let items = try await group.next() {
                    if nextBatch < batches.count {
                        let ids = batches[nextBatch]
                        nextBatch += 1
                        group.addTask { try await server.items(ids) }
                    }
                    for item in items {
                        pendingUpsert.append(item.library == library.id ? item : item.in(library))
                    }
                    // Coalesce up to 400 items per transaction so observers aren't woken every 100 rows.
                    if pendingUpsert.count >= Self.fetchBatch * 4 {
                        let chunk = pendingUpsert
                        pendingUpsert.removeAll(keepingCapacity: true)
                        try await store.upsert(chunk)
                        report(library, added: chunk.count)
                    }
                }
            }
            if !pendingUpsert.isEmpty {
                try await store.upsert(pendingUpsert)
                report(library, added: pendingUpsert.count)
            }
        }
        try await store.markSynced(library.id, at: Date())
        return false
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
