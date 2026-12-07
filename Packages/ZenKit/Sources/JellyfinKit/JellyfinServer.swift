import Foundation
import ZenCore

/// `MediaServer` over Jellyfin 12.x's HTTP API.
public struct JellyfinServer: MediaServer {
    public let account: Account
    let connection: Connection

    public init(account: Account, device: JellyfinDevice, session: URLSession = .shared) {
        self.account = account
        connection = Connection(baseURL: account.baseURL, device: device, token: account.token, session: session)
    }

    static let itemTypes = "Movie,Series,Season,Episode"
    static let pageSize = 500
    static let sweepPageSize = 2000
    static let idBatchSize = 100

    /// Everything a `MediaItem` holds. MediaSources, Chapters and Trickplay are left
    /// out because they are heavy and only playback needs them.
    static let rowQuery: [String: String] = [
        "fields": "Overview,Genres,ProviderIds,DateCreated,Etag,SortName",
        "enableUserData": "true",
        "enableImageTypes": "Primary,Backdrop,Thumb,Logo",
        "imageTypeLimit": "1",
    ]

    public func libraries() async throws -> [Library] {
        let views: QueryResultDTO<ItemDTO> = try await connection.get("/UserViews")
        return views.Items.compactMap(\.library)
    }

    public func allItems(in library: Library) -> AsyncThrowingStream<[MediaItem], Error> {
        let query = Self.rowQuery.merging([
            "parentId": library.id.rawValue, "recursive": "true", "includeItemTypes": Self.itemTypes, "sortBy": "SortName",
        ]) { $1 }
        return pages(query, size: Self.pageSize) { $0.compactMap { $0.mediaItem(library: library.id) } }
    }

    public func fingerprints(in library: Library) async throws -> [ItemFingerprint] {
        // Images off and only Etag requested: the smallest row Jellyfin returns.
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

    public func items(_ ids: [ItemID]) async throws -> [MediaItem] {
        var items: [MediaItem] = []
        for start in stride(from: 0, to: ids.count, by: Self.idBatchSize) {
            let batch = ids[start..<min(start + Self.idBatchSize, ids.count)]
            let query = Self.rowQuery.merging(["ids": batch.map(\.rawValue).joined(separator: ",")]) { $1 }
            let page: QueryResultDTO<ItemDTO> = try await connection.get("/Items", query)
            items += page.Items.compactMap { $0.mediaItem() }
        }
        return items
    }

    public func continueWatching() async throws -> [MediaItem] {
        try await rows("/UserItems/Resume", ["limit": "20", "mediaTypes": "Video"])
    }

    public func nextUp() async throws -> [MediaItem] {
        try await rows("/Shows/NextUp", ["limit": "20", "enableResumable": "false", "enableRewatching": "false"])
    }

    /// Seasons of a series, or episodes of a season, in broadcast order.
    public func children(of item: ItemID) async throws -> [MediaItem] {
        let parents: QueryResultDTO<ItemDTO> = try await connection.get(
            "/Items", ["ids": item.rawValue, "enableImages": "false", "enableUserData": "false"]
        )
        switch parents.Items.first.map({ ($0.kind, $0.SeriesId) }) {
        case (.series, _)?:
            return try await rows("/Shows/\(item.rawValue)/Seasons", [:])
        case (.season, let series?)?:
            return try await rows("/Shows/\(series)/Episodes", ["seasonId": item.rawValue])
        default:
            throw JellyfinError.noChildren(item)
        }
    }

    public func playbackSource(for item: ItemID) async throws -> PlaybackSource {
        let id = item.rawValue
        async let details: ItemDTO = connection.get("/Items/\(id)")
        async let info: PlaybackInfoResponseDTO = connection.post("/Items/\(id)/PlaybackInfo", body: PlaybackInfoRequestDTO())
        async let segments: QueryResultDTO<MediaSegmentDTO> = connection.get("/MediaSegments/\(id)")
        return try await connection.playbackSource(item: details, info: info, segments: segments.Items)
    }

    /// Addon playback is recorded on the Apple TV, so only server origins reach Jellyfin.
    public func report(_ event: PlaybackEvent, for origin: PlaybackOrigin) async throws {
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

    public func setPlayed(_ played: Bool, item: ItemID) async throws {
        try await connection.send(played ? "POST" : "DELETE", "/UserPlayedItems/\(item.rawValue)")
    }

    /// Approves a Quick Connect code another client is showing (Seerr's, for one), as this user.
    public func authorizeQuickConnect(code: String) async throws {
        try await connection.send("POST", "/QuickConnect/Authorize", ["code": code])
    }

    /// Image endpoints need no token, so the URL stays a stable cache key.
    public func imageURL(_ ref: ImageRef, maxWidth: Int) -> URL {
        connection.url(
            "/Items/\(ref.item.rawValue)/Images/\(ref.kind.wireName)",
            ["tag": ref.tag, "maxWidth": String(maxWidth), "quality": "90"]
        )
    }

    private func rows(_ path: String, _ query: [String: String]) async throws -> [MediaItem] {
        let result: QueryResultDTO<ItemDTO> = try await connection.get(path, Self.rowQuery.merging(query) { $1 })
        return result.Items.compactMap { $0.mediaItem() }
    }

    /// Pages through `/Items` until a short page. Total counts are skipped, which saves the server a COUNT.
    private func pages<T: Sendable>(
        _ query: [String: String], size: Int, _ transform: @escaping @Sendable ([ItemDTO]) -> [T]
    ) -> AsyncThrowingStream<[T], Error> {
        let connection = connection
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
