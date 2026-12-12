import Foundation
import GRDB
import Synchronization
import ZenCore

/// The local copy of one account's library. Browsing reads only from here.
/// The file is a cache: a missing, corrupt or outdated database is replaced
/// by an empty one and the next sync refills it.
public final class LibraryStore: Sendable {
    static let schemaVersion = 3

    private static let observeQueue = DispatchQueue(label: "ZenCache.observe", qos: .userInitiated)

    let pool: DatabasePool
    private let revision = Mutex<UInt64>(0)

    public init(directory: CacheDirectory) throws {
        try FileManager.default.createDirectory(at: directory.root, withIntermediateDirectories: true)
        let url = directory.database
        do {
            pool = try Self.open(url)
        } catch {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(at: URL(filePath: url.path + suffix))
            }
            pool = try Self.open(url)
        }
    }

    private static func open(_ url: URL) throws -> DatabasePool {
        var config = Configuration()
        config.maximumReaderCount = 3
        config.prepareDatabase { db in
            try db.execute(sql: """
                PRAGMA temp_store = MEMORY;
                PRAGMA mmap_size = 33554432;
                PRAGMA cache_size = -8192;
                """)
            if !db.configuration.readonly {
                try db.execute(sql: """
                    PRAGMA synchronous = NORMAL;
                    PRAGMA journal_size_limit = 16777216;
                    """)
            }
        }
        let pool = try DatabasePool(path: url.path, configuration: config)
        // Fast path: check schema version with a read-only transaction so warm launches
        // never acquire an exclusive write lock.
        let needsSchema: Bool = try pool.read { db in
            guard try db.tableExists("meta") else { return true }
            let version = try Int.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'schema_version'")
            guard version == schemaVersion else { throw OutdatedSchema() }
            return false
        }
        if needsSchema {
            try pool.write { db in
                guard try !db.tableExists("meta") else { return }
                try db.execute(sql: schema)
            }
        }
        return pool
    }

    private struct OutdatedSchema: Error {}

    public func fetch<Value>(_ query: LibraryQuery<Value>) throws -> Value {
        try pool.read(query.fetch)
    }

    /// Runs two queries in one read transaction so callers avoid repeated reader-lock hops.
    public func fetch<A, B>(_ a: LibraryQuery<A>, _ b: LibraryQuery<B>) throws -> (A, B) {
        try pool.read { db in (try a.fetch(db), try b.fetch(db)) }
    }

    /// Runs a batch of queries against a single consistent snapshot in one read transaction.
    public func fetchBatch<Key: Hashable & Sendable, Value>(
        _ queries: [(Key, LibraryQuery<Value>)]
    ) throws -> [Key: Value] {
        try pool.read { db in
            var results: [Key: Value] = [:]
            results.reserveCapacity(queries.count)
            for (key, query) in queries {
                results[key] = try query.fetch(db)
            }
            return results
        }
    }

    /// Fetches `query` and returns its result alongside the store's current write revision,
    /// which can be passed to `observeChanges(to:initial:since:)` to skip a redundant initial read.
    public func snapshot<Value>(_ query: LibraryQuery<Value>) throws -> (value: Value, revision: UInt64) {
        let rev = revision.withLock { $0 }
        let value = try pool.read(query.fetch)
        return (value, rev)
    }

    /// Current write revision for batching multiple `fetch` calls with `observeChanges`.
    public var currentRevision: UInt64 { revision.withLock { $0 } }

    /// The query's result now, then again after every commit that changes it.
    public func observe<Value>(_ query: LibraryQuery<Value>) -> AsyncThrowingStream<Value, Error> {
        let observation = ValueObservation.tracking(query.fetch).removeDuplicates()
        let pool = pool
        return AsyncThrowingStream { continuation in
            let cancellable = observation.start(
                in: pool,
                scheduling: .async(onQueue: Self.observeQueue),
                onError: { continuation.finish(throwing: $0) },
                onChange: { continuation.yield($0) }
            )
            continuation.onTermination = { _ in cancellable.cancel() }
        }
    }

    private struct ChangeObservationState<Value: Sendable>: @unchecked Sendable {
        var last: Value
        var cancellable: AnyDatabaseCancellable?
        var cancelled = false
        var readPending = false
        var readInFlight = false
        init(_ initial: Value) { self.last = initial }
    }

    /// Emits whenever a commit changes `query`'s result relative to `initial`, without running
    /// a duplicate initial fetch unless a write landed after `since`.
    public func observeChanges<Value>(
        to query: LibraryQuery<Value>,
        initial: Value,
        since: UInt64
    ) -> AsyncThrowingStream<Value, Error> {
        let pool = pool
        let tables = query.tables
        return AsyncThrowingStream { continuation in
            let state = Mutex(ChangeObservationState(initial))

            @Sendable func scheduleRead() {
                let shouldStart = state.withLock { s -> Bool in
                    guard !s.cancelled else { return false }
                    if s.readInFlight {
                        s.readPending = true
                        return false
                    }
                    s.readInFlight = true
                    s.readPending = false
                    return true
                }
                guard shouldStart else { return }
                pool.asyncRead { result in
                    do {
                        let db = try result.get()
                        let next = try query.fetch(db)
                        // Compare outside the lock so GRDB's writer queue never stalls on deep equality.
                        let previous = state.withLock { $0.last }
                        let changed = next != previous
                        let (shouldYield, shouldRepeat) = state.withLock { s -> (Bool, Bool) in
                            s.readInFlight = false
                            guard !s.cancelled else { return (false, false) }
                            if changed { s.last = next }
                            return (changed, s.readPending)
                        }
                        if shouldYield { continuation.yield(next) }
                        if shouldRepeat { scheduleRead() }
                    } catch {
                        state.withLock { $0.readInFlight = false; $0.cancelled = true }
                        continuation.finish(throwing: error)
                    }
                }
            }

            Self.observeQueue.async {
                let isCancelled = state.withLock { $0.cancelled }
                guard !isCancelled else { return }
                let regions: [any DatabaseRegionConvertible] = tables.map { Table($0) }
                let observation = DatabaseRegionObservation(tracking: regions)
                let cancellable = observation.start(
                    in: pool,
                    onError: { error in
                        state.withLock { $0.cancelled = true }
                        continuation.finish(throwing: error)
                    },
                    onChange: { _ in
                        scheduleRead()
                    }
                )
                let needsCatchUp = state.withLock { s -> Bool in
                    if s.cancelled {
                        cancellable.cancel()
                        return false
                    }
                    s.cancellable = cancellable
                    return self.currentRevision != since
                }
                if needsCatchUp { scheduleRead() }
            }

            continuation.onTermination = { _ in
                let cancellable = state.withLock { s -> AnyDatabaseCancellable? in
                    s.cancelled = true
                    let c = s.cancellable
                    s.cancellable = nil
                    return c
                }
                cancellable?.cancel()
            }
        }
    }

    /// Inserts new items and overwrites stored ones, in one transaction.
    public func upsert(_ items: [MediaItem]) async throws {
        guard !items.isEmpty else { return }
        try await pool.write { db in try Self.upsert(items, db) }
        bumpRevision()
    }

    /// Updates only the watched/progress columns for `updates`, avoiding blob rewrites and FTS triggers.
    public func updateUserData(_ updates: [ItemID: UserData]) async throws {
        try await reconcile(removing: [], userData: updates)
    }

    /// Updates SQLite planner statistics cheaply when tables have grown significantly.
    public func optimize() async {
        try? await pool.write { db in
            try db.execute(sql: "PRAGMA optimize")
        }
    }

    private func bumpRevision() {
        revision.withLock { $0 &+= 1 }
    }

    // MARK: Sync bookkeeping

    /// True if the store currently has at least one row for `library`.
    func hasItems(in library: ItemID) throws -> Bool {
        try pool.read { db in
            try Int.fetchOne(db, sql: "SELECT 1 FROM items WHERE library_id = ? LIMIT 1", arguments: [library.rawValue]) != nil
        }
    }

    /// Drops any rows in `library` whose id is not in `keeping` (repairs an interrupted pull).
    func prune(in library: ItemID, keeping: Set<ItemID>) async throws {
        let stale: [ItemID] = try await pool.read { db in
            var stale: [ItemID] = []
            let rows = try Row.fetchCursor(db, sql: "SELECT id FROM items WHERE library_id = ?", arguments: [library.rawValue])
            while let row = try rows.next() {
                let id = ItemID(rawValue: row[0])
                if !keeping.contains(id) { stale.append(id) }
            }
            return stale
        }
        guard !stale.isEmpty else { return }
        try await pool.write { db in
            let delete = try db.cachedStatement(sql: "DELETE FROM items WHERE id = ?")
            for id in stale { try delete.execute(arguments: [id.rawValue]) }
        }
        bumpRevision()
    }

    /// What the store holds for each of the library's items, to diff against the server's sweep.
    /// Reads directly from the covering index `items_fingerprints` with zero blob or JSON reads.
    func fingerprints(in library: ItemID) throws -> [ItemID: ItemFingerprint] {
        try pool.read { db in
            var result: [ItemID: ItemFingerprint] = [:]
            result.reserveCapacity(512)
            let rows = try Row.fetchCursor(
                db,
                sql: "SELECT id, etag, played, position, last_played, favorite, unplayed_count FROM items WHERE library_id = ?",
                arguments: [library.rawValue]
            )
            while let row = try rows.next() {
                let id = ItemID(rawValue: row[0])
                let etag: String? = row[1]
                let userData = Self.readUserData(row, offset: 2)
                result[id] = ItemFingerprint(id: id, etag: etag, userData: userData)
            }
            return result
        }
    }

    /// Applies a sweep's cheap findings in one transaction: drops `removed` and
    /// replaces the user data columns of the items in `userData` in place (no blob rewrite, no FTS trigger).
    func reconcile(removing removed: [ItemID], userData: [ItemID: UserData]) async throws {
        guard !removed.isEmpty || !userData.isEmpty else { return }
        try await pool.write { db in
            if !removed.isEmpty {
                let delete = try db.cachedStatement(sql: "DELETE FROM items WHERE id = ?")
                for id in removed { try delete.execute(arguments: [id.rawValue]) }
            }
            if !userData.isEmpty {
                let update = try db.cachedStatement(sql: """
                    UPDATE items
                    SET played = ?, position = ?, last_played = ?, favorite = ?, unplayed_count = ?
                    WHERE id = ?
                    """)
                for (id, user) in userData {
                    try update.execute(arguments: [
                        user.played,
                        user.position,
                        user.lastPlayed?.timeIntervalSinceReferenceDate,
                        user.favorite,
                        user.unplayedCount,
                        id.rawValue,
                    ])
                }
            }
        }
        bumpRevision()
    }

    /// Records a finished sync of `library`. Stored in `sync_state` so marking a sync never wakes
    /// observers tracking `meta` (such as `.libraries`).
    func markSynced(_ library: ItemID, at date: Date) async throws {
        try await pool.write { db in
            try db.execute(
                sql: "INSERT INTO sync_state(library_id, synced_at) VALUES (?, ?) ON CONFLICT(library_id) DO UPDATE SET synced_at = excluded.synced_at",
                arguments: [library.rawValue, date.timeIntervalSince1970]
            )
        }
        bumpRevision()
    }

    /// Stores the server's library list in its order, and forgets items and sync
    /// records of libraries the server no longer has.
    func setLibraries(_ libraries: [Library]) async throws {
        let encoder = JSONEncoder()
        let list = try encoder.encode(libraries)
        let json = String(decoding: try encoder.encode(libraries.map(\.id.rawValue)), as: UTF8.self)
        try await pool.write { db in
            try db.execute(
                sql: "INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                arguments: [Self.librariesKey, list]
            )
            try db.execute(
                sql: "DELETE FROM items WHERE library_id NOT IN (SELECT value FROM json_each(?))",
                arguments: [json]
            )
            try db.execute(
                sql: "DELETE FROM sync_state WHERE library_id NOT IN (SELECT value FROM json_each(?))",
                arguments: [json]
            )
        }
        bumpRevision()
    }

    static let librariesKey = "libraries"

    @inline(__always)
    static func readUserData(_ row: Row, offset: Int) -> UserData {
        let played: Bool = row[offset]
        let position: Double = row[offset + 1]
        let lastPlayed: Double? = row[offset + 2]
        let favorite: Bool = row[offset + 3]
        let unplayedCount: Int? = row[offset + 4]
        return UserData(
            played: played,
            position: position,
            lastPlayed: lastPlayed.map(Date.init(timeIntervalSinceReferenceDate:)),
            favorite: favorite,
            unplayedCount: unplayedCount
        )
    }

    private static func upsert(_ items: [MediaItem], _ db: Database) throws {
        let statement = try db.cachedStatement(sql: """
            INSERT INTO items(id, kind, library_id, series_id, season_id, season_number, episode_number,
                              name, series_name, sort_name, date_added, premiere_date,
                              played, position, last_played, favorite, unplayed_count, tmdb_id, etag, blob)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                kind = excluded.kind, library_id = excluded.library_id, series_id = excluded.series_id,
                season_id = excluded.season_id, season_number = excluded.season_number,
                episode_number = excluded.episode_number, name = excluded.name,
                series_name = excluded.series_name, sort_name = excluded.sort_name,
                date_added = excluded.date_added, premiere_date = excluded.premiere_date,
                played = excluded.played, position = excluded.position,
                last_played = excluded.last_played, favorite = excluded.favorite,
                unplayed_count = excluded.unplayed_count, tmdb_id = excluded.tmdb_id,
                etag = excluded.etag, blob = excluded.blob
            """)
        var encoder = MediaItemCodec.Encoder()
        for item in items {
            var seriesID: ItemID?, seasonID: ItemID?, seasonNumber: Int?, episodeNumber: Int?, seriesName: String?
            switch item.placement {
            case .standalone: break
            case .season(let series, let number): seriesID = series; seasonNumber = number
            case .episode(let e):
                seriesID = e.seriesID; seriesName = e.seriesName; seasonID = e.seasonID
                seasonNumber = e.season; episodeNumber = e.number
            }
            let user = item.userData
            let tmdbID: Int? = (item.kind == .movie || item.kind == .series) ? item.tmdbID.flatMap(Int.init) : nil
            let blob = encoder.encode(item)
            try statement.execute(arguments: [
                item.id.rawValue, item.kind.rawValue, item.library?.rawValue, seriesID?.rawValue, seasonID?.rawValue,
                seasonNumber, episodeNumber, item.name, seriesName, item.sortName,
                item.dateAdded?.timeIntervalSinceReferenceDate, item.premiereDate?.timeIntervalSinceReferenceDate,
                user.played, user.position, user.lastPlayed?.timeIntervalSinceReferenceDate, user.favorite,
                user.unplayedCount, tmdbID, item.etag, blob,
            ])
        }
    }

    private static let schema = """
        CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value);
        INSERT INTO meta(key, value) VALUES ('schema_version', \(schemaVersion));
        CREATE TABLE sync_state (library_id TEXT PRIMARY KEY NOT NULL, synced_at REAL NOT NULL);

        CREATE TABLE items (
            id TEXT PRIMARY KEY NOT NULL,
            kind TEXT NOT NULL,
            library_id TEXT,
            series_id TEXT,
            season_id TEXT,
            season_number INTEGER,
            episode_number INTEGER,
            name TEXT NOT NULL,
            series_name TEXT,
            sort_name TEXT NOT NULL COLLATE NOCASE,
            date_added REAL,
            premiere_date REAL,
            played INTEGER NOT NULL,
            position REAL NOT NULL,
            last_played REAL,
            favorite INTEGER NOT NULL,
            unplayed_count INTEGER,
            tmdb_id INTEGER,
            etag TEXT,
            blob BLOB NOT NULL
        );
        CREATE INDEX items_by_name ON items(library_id, kind, sort_name, id);
        CREATE INDEX items_by_added ON items(library_id, kind, date_added DESC, id);
        CREATE INDEX items_fingerprints ON items(library_id, id, etag, played, position, last_played, favorite, unplayed_count);
        CREATE INDEX items_recent ON items(date_added DESC) WHERE kind IN ('movie', 'episode');
        CREATE INDEX items_recent_lib ON items(library_id, date_added DESC) WHERE kind IN ('movie', 'episode');
        CREATE INDEX items_resume ON items(last_played DESC) WHERE played = 0 AND position > 0;
        CREATE INDEX items_resume_lib ON items(library_id, last_played DESC) WHERE played = 0 AND position > 0;
        CREATE INDEX items_seasons ON items(series_id, kind, season_number, episode_number, sort_name) WHERE series_id IS NOT NULL;
        CREATE INDEX items_episodes ON items(season_id, episode_number, sort_name) WHERE season_id IS NOT NULL;
        CREATE INDEX items_tmdb ON items(kind, tmdb_id, id) WHERE tmdb_id IS NOT NULL;

        CREATE VIRTUAL TABLE items_fts USING fts5(
            name, series_name, content = 'items', content_rowid = 'rowid',
            tokenize = 'unicode61 remove_diacritics 2', prefix = '1 2 3'
        );
        CREATE TRIGGER items_fts_insert AFTER INSERT ON items
        WHEN new.kind != 'season' BEGIN
            INSERT INTO items_fts(rowid, name, series_name) VALUES (new.rowid, new.name, new.series_name);
        END;
        CREATE TRIGGER items_fts_delete AFTER DELETE ON items
        WHEN old.kind != 'season' BEGIN
            INSERT INTO items_fts(items_fts, rowid, name, series_name) VALUES ('delete', old.rowid, old.name, old.series_name);
        END;
        CREATE TRIGGER items_fts_update AFTER UPDATE ON items
        WHEN old.kind != 'season' AND new.kind != 'season' AND (old.name IS NOT new.name OR old.series_name IS NOT new.series_name) BEGIN
            INSERT INTO items_fts(items_fts, rowid, name, series_name) VALUES ('delete', old.rowid, old.name, old.series_name);
            INSERT INTO items_fts(rowid, name, series_name) VALUES (new.rowid, new.name, new.series_name);
        END;
        CREATE TRIGGER items_fts_update_to_season AFTER UPDATE ON items
        WHEN old.kind != 'season' AND new.kind = 'season' BEGIN
            INSERT INTO items_fts(items_fts, rowid, name, series_name) VALUES ('delete', old.rowid, old.name, old.series_name);
        END;
        CREATE TRIGGER items_fts_update_from_season AFTER UPDATE ON items
        WHEN old.kind = 'season' AND new.kind != 'season' BEGIN
            INSERT INTO items_fts(rowid, name, series_name) VALUES (new.rowid, new.name, new.series_name);
        END;
        """
}
