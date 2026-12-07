import Foundation
import ZenCore

/// The `MediaServer` surface over the shared HTTP API. `JellyfinServer` and `EmbyServer`
/// are its public faces; each picks the dialect.
package struct ServerCore: Sendable {
    package let account: Account
    package let connection: Connection

    package init(dialect: Dialect, account: Account, device: ClientDevice, session: URLSession) {
        self.account = account
        connection = Connection(dialect: dialect, baseURL: account.baseURL, device: device, token: account.token, session: session)
    }

    private var dialect: Dialect { connection.dialect }

    static let itemTypes = "Movie,Series,Season,Episode"
    static let pageSize = 500
    static let sweepPageSize = 2000
    static let idBatchSize = 100

    /// Everything a `MediaItem` holds. MediaSources, Chapters and Trickplay are left
    /// out because they are heavy and only playback needs them. Emby sends the year, premiere
    /// date and ratings only when asked; Jellyfin always sends them and skips names it does not know.
    static let rowQuery: [String: String] = [
        "fields": "Overview,Genres,ProviderIds,DateCreated,Etag,SortName,ProductionYear,PremiereDate,OfficialRating,CommunityRating,CriticRating",
        "enableUserData": "true",
        "enableImageTypes": "Primary,Backdrop,Thumb,Logo",
        "imageTypeLimit": "1",
    ]

    /// Jellyfin defaults to the token's user; Emby leaves out user data unless asked by id.
    private func scoped(_ query: [String: String]) -> [String: String] {
        query.merging(["userId": account.user.rawValue]) { $1 }
    }

    private func path(_ route: UserRoute) -> String { dialect.path(route, user: account.user) }

    package func libraries() async throws -> [Library] {
        let views: QueryResultDTO<ItemDTO> = try await connection.get(path(.views))
        return views.Items.compactMap(\.library)
    }

    package func allItems(in library: Library) -> AsyncThrowingStream<[MediaItem], Error> {
        let query = Self.rowQuery.merging([
            "parentId": library.id.rawValue, "recursive": "true", "includeItemTypes": Self.itemTypes, "sortBy": "SortName",
        ]) { $1 }
        return pages(query, size: Self.pageSize) { $0.compactMap { $0.mediaItem(library: library.id) } }
    }

    /// Both servers' `Etag` changes when an item's metadata is saved. Emby gives every item
    /// the same Etag until its first save after the scan, which is still a correct per-item signal.
    package func fingerprints(in library: Library) async throws -> [ItemFingerprint] {
        // Images off and only Etag requested: the smallest row either server returns.
        let query = [
            "parentId": library.id.rawValue, "recursive": "true", "includeItemTypes": Self.itemTypes,
            "fields": "Etag", "enableImages": "false", "enableUserData": "true",
        ]
        var all: [ItemFingerprint] = []
        for try await page in pages(query, size: Self.sweepPageSize, { $0.map(\.fingerprint) }) {
            all += page
        }
        return all
    }

    package func items(_ ids: [ItemID]) async throws -> [MediaItem] {
        var items: [MediaItem] = []
        for start in stride(from: 0, to: ids.count, by: Self.idBatchSize) {
            let batch = ids[start..<min(start + Self.idBatchSize, ids.count)]
            let query = Self.rowQuery.merging(["ids": batch.map(\.rawValue).joined(separator: ",")]) { $1 }
            let page: QueryResultDTO<ItemDTO> = try await connection.get("/Items", scoped(query))
            items += page.Items.compactMap { $0.mediaItem() }
        }
        return items
    }

    package func continueWatching() async throws -> [MediaItem] {
        try await rows(path(.resume), ["limit": "20", "mediaTypes": "Video"])
    }

    package func nextUp() async throws -> [MediaItem] {
        try await rows("/Shows/NextUp", dialect.nextUpQuery.merging(["limit": "20"]) { $1 })
    }

    /// Seasons of a series, or episodes of a season, in broadcast order.
    package func children(of item: ItemID) async throws -> [MediaItem] {
        let parents: QueryResultDTO<ItemDTO> = try await connection.get(
            "/Items", ["ids": item.rawValue, "enableImages": "false", "enableUserData": "false"]
        )
        switch parents.Items.first.map({ ($0.kind, $0.SeriesId) }) {
        case (.series, _)?:
            return try await rows("/Shows/\(item.rawValue)/Seasons", [:])
        case (.season, let series?)?:
            return try await rows("/Shows/\(series)/Episodes", ["seasonId": item.rawValue])
        default:
            throw MediaBrowserError.noChildren(item)
        }
    }

    package func playbackSource(for item: ItemID) async throws -> PlaybackSource {
        let id = item.rawValue
        async let details: ItemDTO = connection.get(path(.item(item)))
        async let info: PlaybackInfoResponseDTO = connection.post("/Items/\(id)/PlaybackInfo", scoped([:]), body: PlaybackInfoRequestDTO())
        async let segments = mediaSegments(id)
        return try await connection.playbackSource(item: details, info: info, segments: segments)
    }

    private func mediaSegments(_ id: String) async throws -> [MediaSegmentDTO] {
        guard dialect.hasMediaSegments else { return [] }
        let result: QueryResultDTO<MediaSegmentDTO> = try await connection.get("/MediaSegments/\(id)")
        return result.Items
    }

    /// Addon playback is recorded on the Apple TV, so only server origins reach the server.
    package func report(_ event: PlaybackEvent, for origin: PlaybackOrigin) async throws {
        guard case .server(let item, let mediaSourceID, let playSessionID) = origin else { return }
        var body = PlaybackReportDTO(ItemId: item.rawValue, MediaSourceId: mediaSourceID, PlaySessionId: playSessionID, PositionTicks: 0)
        let path: String
        switch event {
        case .started(let position):
            path = "/Sessions/Playing"
            body.PositionTicks = Wire.ticks(position)
            body.PlayMethod = "DirectPlay"; body.CanSeek = true; body.IsPaused = false
        case .progress(let position, let paused):
            path = "/Sessions/Playing/Progress"
            body.PositionTicks = Wire.ticks(position)
            body.PlayMethod = "DirectPlay"; body.CanSeek = true; body.IsPaused = paused
        case .stopped(let position):
            path = "/Sessions/Playing/Stopped"
            body.PositionTicks = Wire.ticks(position)
        }
        try await connection.send("POST", path, body: body)
    }

    package func setPlayed(_ played: Bool, item: ItemID) async throws {
        try await connection.send(played ? "POST" : "DELETE", path(.played(item)))
    }

    /// Image endpoints need no token, so the URL stays a stable cache key.
    package func imageURL(_ ref: ImageRef, maxWidth: Int) -> URL {
        connection.url(
            "/Items/\(ref.item.rawValue)/Images/\(ref.kind.wireName)",
            ["tag": ref.tag, "maxWidth": String(maxWidth), "quality": "90"]
        )
    }

    private func rows(_ path: String, _ query: [String: String]) async throws -> [MediaItem] {
        let result: QueryResultDTO<ItemDTO> = try await connection.get(path, scoped(Self.rowQuery.merging(query) { $1 }))
        return result.Items.compactMap { $0.mediaItem() }
    }

    /// Pages through `/Items` until a short page. Total counts are skipped, which saves the server a COUNT.
    private func pages<T: Sendable>(
        _ query: [String: String], size: Int, _ transform: @escaping @Sendable ([ItemDTO]) -> [T]
    ) -> AsyncThrowingStream<[T], Error> {
        let connection = connection
        let query = scoped(query)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var start = 0
                    while true {
                        let page: QueryResultDTO<ItemDTO> = try await connection.get("/Items", query.merging([
                            "startIndex": String(start), "limit": String(size), "enableTotalRecordCount": "false",
                        ]) { $1 })
                        continuation.yield(transform(page.Items))
                        if page.Items.count < size { break }
                        start += size
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
