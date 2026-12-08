import Foundation
import GRDB
import ZenCore

/// The local copy of one account's library. Browsing reads only from here.
/// The file is a cache: a missing, corrupt or outdated database is replaced
/// by an empty one and the next sync refills it.
public final class LibraryStore: Sendable {
    static let schemaVersion = 1

    let pool: DatabasePool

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
        let pool = try DatabasePool(path: url.path)
        try pool.write { db in
            guard try db.tableExists("meta") else { return try db.execute(sql: schema) }
            let version = try Int.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'schema_version'")
            guard version == schemaVersion else { throw OutdatedSchema() }
        }
        return pool
    }

    private struct OutdatedSchema: Error {}

    public func fetch<Value>(_ query: LibraryQuery<Value>) throws -> Value {
        try pool.read(query.fetch)
    }

    /// The query's result now, then again after every commit that changes it.
    public func observe<Value>(_ query: LibraryQuery<Value>) -> AsyncThrowingStream<Value, Error> {
        let observation = ValueObservation.tracking(query.fetch).removeDuplicates()
        let pool = pool
        return AsyncThrowingStream { continuation in
            let cancellable = observation.start(
                in: pool,
                scheduling: .async(onQueue: DispatchQueue(label: "ZenCache.observe")),
                onError: { continuation.finish(throwing: $0) },
                onChange: { continuation.yield($0) }
            )
            continuation.onTermination = { _ in cancellable.cancel() }
        }
    }

    /// Inserts new items and overwrites stored ones, in one transaction.
    public func upsert(_ items: [MediaItem]) async throws {
        try await pool.write { db in try Self.upsert(items, db) }
    }

    // MARK: Sync bookkeeping

    /// What the store holds for each of the library's items, to diff against the server's sweep.
    func fingerprints(in library: ItemID) throws -> [ItemID: ItemFingerprint] {
        try pool.read { db in
            let decoder = JSONDecoder()
            var result: [ItemID: ItemFingerprint] = [:]
            let rows = try Row.fetchCursor(db, sql: "SELECT id, etag, user_data FROM items WHERE library_id = ?", arguments: [library.rawValue])
            while let row = try rows.next() {
                let id = ItemID(rawValue: row[0])
                result[id] = ItemFingerprint(id: id, etag: row[1], userData: try decoder.decode(UserData.self, from: row[2] as Data))
            }
            return result
        }
    }

    /// Applies a sweep's cheap findings in one transaction: drops `removed` and
    /// replaces the user data of the items in `userData`.
    func reconcile(removing removed: [ItemID], userData: [ItemID: UserData]) async throws {
        try await pool.write { db in
            let delete = try db.cachedStatement(sql: "DELETE FROM items WHERE id = ?")
            for id in removed { try delete.execute(arguments: [id.rawValue]) }
            let decoder = JSONDecoder()
            let patched = try userData.compactMap { id, userData -> MediaItem? in
                guard let json = try Data.fetchOne(db, sql: "SELECT json FROM items WHERE id = ?", arguments: [id.rawValue]) else { return nil }
                var item = try decoder.decode(MediaItem.self, from: json)
                item.userData = userData
                return item
            }
            try Self.upsert(patched, db)
        }
    }

    /// Records a finished sync of `library`. A library with no record has never completed a full pull.
    func markSynced(_ library: ItemID, at date: Date) async throws {
        try await pool.write { db in
            try db.execute(
                sql: "INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                arguments: [Self.syncedKey(library), date.timeIntervalSince1970]
            )
        }
    }

    /// Stores the server's library list in its order, and forgets items and sync
    /// records of libraries the server no longer has.
    func setLibraries(_ libraries: [Library]) async throws {
        let list = try JSONEncoder().encode(libraries)
        let json = String(decoding: try JSONEncoder().encode(libraries.map(\.id.rawValue)), as: UTF8.self)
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
                sql: "DELETE FROM meta WHERE key LIKE 'synced.%' AND substr(key, 8) NOT IN (SELECT value FROM json_each(?))",
                arguments: [json]
            )
        }
    }

    static func syncedKey(_ library: ItemID) -> String { "synced.\(library.rawValue)" }
    static let librariesKey = "libraries"

    private static func upsert(_ items: [MediaItem], _ db: Database) throws {
        let statement = try db.cachedStatement(sql: """
            INSERT INTO items(id, kind, library_id, series_id, season_id, season_number, episode_number,
                              name, series_name, sort_name, date_added, premiere_date,
                              played, position, last_played, favorite, etag, user_data, json)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                kind = excluded.kind, library_id = excluded.library_id, series_id = excluded.series_id,
                season_id = excluded.season_id, season_number = excluded.season_number,
                episode_number = excluded.episode_number, name = excluded.name,
                series_name = excluded.series_name, sort_name = excluded.sort_name,
                date_added = excluded.date_added, premiere_date = excluded.premiere_date,
                played = excluded.played, position = excluded.position,
                last_played = excluded.last_played, favorite = excluded.favorite,
                etag = excluded.etag, user_data = excluded.user_data, json = excluded.json
            """)
        let encoder = JSONEncoder()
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
            try statement.execute(arguments: [
                item.id.rawValue, item.kind.rawValue, item.library?.rawValue, seriesID?.rawValue, seasonID?.rawValue,
                seasonNumber, episodeNumber, item.name, seriesName, item.sortName,
                item.dateAdded?.timeIntervalSince1970, item.premiereDate?.timeIntervalSince1970,
                user.played, user.position, user.lastPlayed?.timeIntervalSince1970, user.favorite,
                item.etag, try encoder.encode(user), try encoder.encode(item),
            ])
        }
    }

    private static let schema = """
        CREATE TABLE meta (key TEXT PRIMARY KEY NOT NULL, value);
        INSERT INTO meta(key, value) VALUES ('schema_version', \(schemaVersion));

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
            etag TEXT,
            user_data BLOB NOT NULL,
            json BLOB NOT NULL
        );
        CREATE INDEX items_by_name ON items(library_id, kind, sort_name, id);
        CREATE INDEX items_by_added ON items(library_id, kind, date_added DESC, id);
        CREATE INDEX items_recent ON items(date_added DESC) WHERE kind IN ('movie', 'episode');
        CREATE INDEX items_resume ON items(last_played DESC) WHERE played = 0 AND position > 0;
        CREATE INDEX items_seasons ON items(series_id, kind, season_number);
        CREATE INDEX items_episodes ON items(season_id, episode_number);

        CREATE VIRTUAL TABLE items_fts USING fts5(
            name, series_name, content = 'items', content_rowid = 'rowid',
            tokenize = 'unicode61 remove_diacritics 2', prefix = '1 2 3'
        );
        CREATE TRIGGER items_fts_insert AFTER INSERT ON items BEGIN
            INSERT INTO items_fts(rowid, name, series_name) VALUES (new.rowid, new.name, new.series_name);
        END;
        CREATE TRIGGER items_fts_delete AFTER DELETE ON items BEGIN
            INSERT INTO items_fts(items_fts, rowid, name, series_name) VALUES ('delete', old.rowid, old.name, old.series_name);
        END;
        CREATE TRIGGER items_fts_update AFTER UPDATE ON items
        WHEN old.name IS NOT new.name OR old.series_name IS NOT new.series_name BEGIN
            INSERT INTO items_fts(items_fts, rowid, name, series_name) VALUES ('delete', old.rowid, old.name, old.series_name);
            INSERT INTO items_fts(rowid, name, series_name) VALUES (new.rowid, new.name, new.series_name);
        END;
        """
}
