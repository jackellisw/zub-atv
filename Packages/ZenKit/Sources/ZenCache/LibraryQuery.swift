import Foundation
import GRDB
import ZenCore

public enum LibrarySort: Sendable {
    /// By sort name, A to Z.
    case name
    /// Newest first.
    case dateAdded
}

/// A read the app makes against `LibraryStore`. One definition serves both
/// `store.fetch(_:)` and `store.observe(_:)`.
public struct LibraryQuery<Value: Sendable & Equatable>: Sendable {
    let tables: [String]
    let fetch: @Sendable (Database) throws -> Value

    init(tables: [String] = ["items"], fetch: @escaping @Sendable (Database) throws -> Value) {
        self.tables = tables
        self.fetch = fetch
    }
}

private let itemColumns = "items.blob, items.played, items.position, items.last_played, items.favorite, items.unplayed_count"

extension LibraryQuery where Value == [MediaItem] {
    /// The library's movies, or its series for a shows library. `page` is a range of row offsets.
    public static func items(in library: Library, sortedBy sort: LibrarySort, page: Range<Int>? = nil) -> Self {
        let kind: ItemKind = library.kind == .movies ? .movie : .series
        let order = switch sort {
        case .name: "sort_name, id"
        case .dateAdded: "date_added DESC, id"
        }
        let limit = page.map { "LIMIT \($0.count) OFFSET \($0.lowerBound)" } ?? ""
        return items(
            "WHERE library_id = ? AND kind = ? ORDER BY \(order) \(limit)",
            [library.id.rawValue, kind.rawValue]
        )
    }

    /// Movies and episodes, newest first, from every library or just `library`.
    public static func recentlyAdded(in library: ItemID? = nil, limit: Int) -> Self {
        let (filter, arguments) = libraryFilter(library)
        return items("WHERE kind IN ('movie', 'episode') \(filter) ORDER BY date_added DESC LIMIT ?", arguments + [limit])
    }

    /// Started but unfinished items, most recently played first, from every library or just `library`.
    public static func continueWatching(in library: ItemID? = nil, limit: Int) -> Self {
        let (filter, arguments) = libraryFilter(library)
        return items("WHERE played = 0 AND position > 0 \(filter) ORDER BY last_played DESC LIMIT ?", arguments + [limit])
    }

    private static func libraryFilter(_ library: ItemID?) -> (String, StatementArguments) {
        library.map { ("AND library_id = ?", [$0.rawValue]) } ?? ("", [])
    }

    public static func seasons(of series: ItemID) -> Self {
        items(
            "WHERE series_id = ? AND kind = 'season' ORDER BY season_number IS NULL, season_number, sort_name",
            [series.rawValue]
        )
    }

    /// Every episode of a series in broadcast order: by season, then episode number.
    public static func episodes(ofSeries series: ItemID) -> Self {
        items(
            """
            WHERE series_id = ? AND kind = 'episode'
            ORDER BY season_number IS NULL, season_number, episode_number IS NULL, episode_number, sort_name
            """,
            [series.rawValue]
        )
    }

    /// A series' own row with its seasons and episodes, in no particular order.
    public static func show(_ series: ItemID) -> Self {
        items("WHERE id = ?1 OR series_id = ?1", [series.rawValue])
    }

    public static func episodes(of season: ItemID) -> Self {
        items(
            "WHERE season_id = ? ORDER BY episode_number IS NULL, episode_number, sort_name",
            [season.rawValue]
        )
    }

    /// Movies, series and episodes whose name (or series name, for episodes)
    /// has words starting with each word typed, best match first.
    public static func search(_ text: String, limit: Int = 50) -> Self {
        guard let pattern = FTS5Pattern(matchingAllPrefixesIn: text) else { return Self { _ in [] } }
        return Self { db in
            try decodeItems(db, sql: """
                SELECT \(itemColumns) FROM items_fts JOIN items ON items.rowid = items_fts.rowid
                WHERE items_fts MATCH ? AND items.kind != 'season'
                ORDER BY bm25(items_fts, 10.0, 1.0) LIMIT ?
                """, arguments: [pattern, limit])
        }
    }

    private static func items(_ clause: String, _ arguments: StatementArguments) -> Self {
        Self { db in
            try decodeItems(db, sql: "SELECT \(itemColumns) FROM items \(clause)", arguments: arguments)
        }
    }
}

extension LibraryQuery where Value == [ItemID: MediaItem] {
    /// Fetches multiple items in one query, keyed by id.
    public static func items(ids: [ItemID]) -> Self {
        guard !ids.isEmpty else { return Self { _ in [:] } }
        let raw = ids.map(\.rawValue)
        return Self { db in
            let placeholders = Array(repeating: "?", count: raw.count).joined(separator: ",")
            let rows = try Row.fetchCursor(
                db,
                sql: "SELECT \(itemColumns) FROM items WHERE id IN (\(placeholders))",
                arguments: StatementArguments(raw)
            )
            var result: [ItemID: MediaItem] = [:]
            result.reserveCapacity(raw.count)
            while let row = try rows.next() {
                let item = try decodeRow(row)
                result[item.id] = item
            }
            return result
        }
    }
}

extension LibraryQuery where Value == MediaItem? {
    public static func item(_ id: ItemID) -> Self {
        Self { db in
            let rows = try Row.fetchCursor(
                db,
                sql: "SELECT \(itemColumns) FROM items WHERE id = ?",
                arguments: [id.rawValue]
            )
            guard let row = try rows.next() else { return nil }
            return try decodeRow(row)
        }
    }
}

/// A movie or show by its TMDB id. TMDB numbers movies and shows separately, so the
/// kind (`.movie` or `.series`) is part of the key.
public struct TMDBKey: Hashable, Sendable {
    public var kind: ItemKind
    public var id: Int
    public init(kind: ItemKind, id: Int) { self.kind = kind; self.id = id }
}

extension LibraryQuery where Value == [TMDBKey: ItemID] {
    /// The server's movies and shows by TMDB id, for telling which TMDB titles the server
    /// already has. Backed by the partial covering index `items_tmdb`.
    public static var byTMDB: Self {
        Self { db in
            let rows = try Row.fetchCursor(db, sql: """
                SELECT kind, tmdb_id, id FROM items
                WHERE tmdb_id IS NOT NULL AND kind IN ('movie', 'series')
                """)
            var index: [TMDBKey: ItemID] = [:]
            index.reserveCapacity(512)
            while let row = try rows.next() {
                guard let kind = ItemKind(rawValue: row[0]), let tmdb: Int = row[1] else { continue }
                index[TMDBKey(kind: kind, id: tmdb)] = ItemID(rawValue: row[2])
            }
            return index
        }
    }
}

extension LibraryQuery where Value == [Library] {
    /// The server's libraries in its order, as the last sync listed them. Empty before the first sync.
    public static var libraries: Self {
        Self(tables: ["meta"]) { db in
            try Data.fetchOne(db, sql: "SELECT value FROM meta WHERE key = ?", arguments: [LibraryStore.librariesKey])
                .map { try JSONDecoder().decode([Library].self, from: $0) } ?? []
        }
    }
}

extension LibraryQuery where Value == Date? {
    /// When the library last finished syncing, or nil if it never has.
    public static func lastSynced(_ library: ItemID) -> Self {
        Self(tables: ["sync_state"]) { db in
            try Double.fetchOne(db, sql: "SELECT synced_at FROM sync_state WHERE library_id = ?", arguments: [library.rawValue])
                .map(Date.init(timeIntervalSince1970:))
        }
    }

    /// Most recent sync timestamp across all libraries in one query.
    public static var latestSync: Self {
        Self(tables: ["sync_state"]) { db in
            try Double.fetchOne(db, sql: "SELECT MAX(synced_at) FROM sync_state")
                .map(Date.init(timeIntervalSince1970:))
        }
    }
}

private func decodeItems(_ db: Database, sql: String, arguments: StatementArguments) throws -> [MediaItem] {
    let rows = try Row.fetchCursor(db, sql: sql, arguments: arguments)
    var items: [MediaItem] = []
    items.reserveCapacity(32)
    while let row = try rows.next() {
        items.append(try decodeRow(row))
    }
    return items
}

@inline(__always)
private func decodeRow(_ row: Row) throws -> MediaItem {
    let userData = LibraryStore.readUserData(row, offset: 1)
    return try row.withUnsafeData(atIndex: 0) { data in
        guard let data else { throw MediaItemCodec.CodecError.invalidFormat }
        return try MediaItemCodec.decode(data, userData: userData)
    }
}
