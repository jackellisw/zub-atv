import Foundation
import Synchronization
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

    /// Each request costs the server a fixed ~75 ms plus the rows it skips, so bigger pages are
    /// faster; full rows stop at 2000 to keep a page's JSON near 5 MB on the Apple TV.
    static let pageSize = 2000
    static let sweepPageSize = 5000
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
        pages(Self.rowQuery, in: library, size: Self.pageSize, as: ItemDTO.self) { $0.compactMap { $0.mediaItem(library: library.id) } }
    }

    /// Both servers' `Etag` changes when an item's metadata is saved. Emby gives every item
    /// the same Etag until its first save after the scan, which is still a correct per-item signal.
    /// Uses lean `FingerprintDTO` (3 fields instead of 42) to minimize JSON decoding cost.
    package func fingerprints(in library: Library) async throws -> [ItemFingerprint] {
        // Images off and only Etag requested: the smallest row either server returns.
        let query = ["fields": "Etag", "enableImages": "false", "enableUserData": "true"]
        var all: [ItemFingerprint] = []
        all.reserveCapacity(512)
        for try await page in pages(query, in: library, size: Self.sweepPageSize, as: FingerprintDTO.self, { $0.map(\.fingerprint) }) {
            all += page
        }
        return all
    }

    package func items(_ ids: [ItemID]) async throws -> [MediaItem] {
        var items: [MediaItem] = []
        items.reserveCapacity(ids.count)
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

    /// One `/Items` request for both rows, each with the media sources, people, trailers, studios
    /// and countries that library rows leave out. Of the people's images, only the primary tag is wanted.
    package func details(for item: ItemID, media: ItemID?) async throws -> ItemDetails {
        let ids = [item.rawValue] + [media?.rawValue].compactMap { $0 }.filter { $0 != item.rawValue }
        let result: QueryResultDTO<ItemDTO> = try await connection.get("/Items", scoped([
            "ids": ids.joined(separator: ","), "fields": "People,MediaSources,LocalTrailerCount,RemoteTrailers,Studios,ProductionLocations,Status,EndDate",
            "enableImageTypes": "Primary", "imageTypeLimit": "1", "enableUserData": "false",
        ]))
        return result.details(item: item, media: media)
    }

    /// The server picks by shared genres, tags and people. Emby 4.10 holds back matches below
    /// an internal score, so it can answer with nothing where Jellyfin finds a few.
    package func similar(to item: ItemID) async throws -> [MediaItem] {
        try await rows("/Items/\(item.rawValue)/Similar", ["limit": "16"])
    }

    package func titles(featuring person: ItemID) async throws -> [MediaItem] {
        try await rows("/Items", [
            "personIds": person.rawValue, "recursive": "true", "includeItemTypes": "Movie,Series",
            "sortBy": "ProductionYear,SortName", "sortOrder": "Descending,Ascending",
        ])
    }

    package func localTrailers(of item: ItemID) async throws -> [ItemID] {
        let trailers: [ItemDTO] = try await connection.get(path(.localTrailers(item)), scoped([:]))
        return trailers.map { ItemID(rawValue: $0.Id) }
    }

    /// Both servers list the theme songs kept with an item under the same route.
    package func themeSong(of item: ItemID) async throws -> URL? {
        let songs: QueryResultDTO<ItemDTO> = try await connection.get("/Items/\(item.rawValue)/ThemeSongs", scoped([:]))
        return songs.Items.first.map { connection.keyedURL("/Audio/\($0.Id)/stream", ["static": "true"]) }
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

    /// Revokes the token, which ends this device's session on the server. A short timeout,
    /// because the app signs out locally either way.
    package func signOut() async throws {
        var connection = connection
        connection.timeout = 5
        try await connection.send("POST", "/Sessions/Logout")
    }

    /// Image endpoints need no token, so the URL stays a stable cache key. JPEG quality 96: on real
    /// posters resized to 640 px it goes half the way from 90 to the server's default of 100 for
    /// 1.4 to 1.7 times the bytes of 90 (docs/research/image-quality.md).
    package func imageURL(_ ref: ImageRef, maxWidth: Int) -> URL {
        // Fast path: Jellyfin/Emby item IDs and image tags are plain hex/alphanumeric.
        if ref.item.rawValue.utf8.allSatisfy(Self.isURLTokenSafe),
           ref.tag.utf8.allSatisfy(Self.isURLTokenSafe) {
            if let fast = URL(string: "\(connection.normalizedBaseURL)/Items/\(ref.item.rawValue)/Images/\(ref.kind.wireName)?maxWidth=\(maxWidth)&quality=96&tag=\(ref.tag)") {
                return fast
            }
        }
        return connection.url(
            "/Items/\(ref.item.rawValue)/Images/\(ref.kind.wireName)",
            ["tag": ref.tag, "maxWidth": String(maxWidth), "quality": "96"]
        )
    }

    private static func isURLTokenSafe(_ byte: UInt8) -> Bool {
        (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 45 || byte == 95 || byte == 46
    }

    private func rows(_ path: String, _ query: [String: String]) async throws -> [MediaItem] {
        let result: QueryResultDTO<ItemDTO> = try await connection.get(path, scoped(Self.rowQuery.merging(query) { $1 }))
        return result.Items.compactMap { $0.mediaItem() }
    }

    /// Pages through `/Items` one item type at a time, each until a short page. For multi-type
    /// libraries (Shows: Series, Season, Episode), the item types stream concurrently so a small
    /// type never waits behind a large one. A single-type query with no sort and no total count is
    /// the cheapest the server answers: on a 12k-item Jellyfin 12.3 library, one mixed-type query
    /// sorted by name took 30 s, per type 2.7 s.
    private func pages<DTO: Decodable & Sendable, T: Sendable>(
        _ query: [String: String], in library: Library, size: Int, as _: DTO.Type, _ transform: @escaping @Sendable ([DTO]) -> [T]
    ) -> AsyncThrowingStream<[T], Error> {
        let connection = connection
        let queries = library.kind.itemTypes.map { type in
            scoped(query.merging([
                "parentId": library.id.rawValue, "recursive": "true", "includeItemTypes": type, "collapseBoxSetItems": "false",
            ]) { $1 })
        }
        // Bounded backpressure: at most 2 pages buffered ahead of the SQLite writer so a fast LAN
        // never buffers an entire 12k-item library in RAM.
        let channel = BoundedPageChannel<[T]>(capacity: 2)
        let producer = Task {
            do {
                if queries.count == 1, let single = queries.first {
                    try await Self.streamPages(single, size: size, as: DTO.self, connection: connection, transform: transform) {
                        try await channel.send($0)
                    }
                } else {
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        for query in queries {
                            group.addTask {
                                try await Self.streamPages(query, size: size, as: DTO.self, connection: connection, transform: transform) {
                                    try await channel.send($0)
                                }
                            }
                        }
                        try await group.waitForAll()
                    }
                }
                channel.finish(throwing: nil)
            } catch {
                channel.finish(throwing: error)
            }
        }
        return AsyncThrowingStream {
            try await withTaskCancellationHandler {
                try await channel.next()
            } onCancel: {
                producer.cancel()
                channel.cancel()
            }
        }
    }

    private static func streamPages<DTO: Decodable & Sendable, T: Sendable>(
        _ query: [String: String],
        size: Int,
        as _: DTO.Type,
        connection: Connection,
        transform: @Sendable ([DTO]) -> [T],
        yield: @Sendable ([T]) async throws -> Void
    ) async throws {
        var start = 0
        while !Task.isCancelled {
            let page: QueryResultDTO<DTO> = try await connection.get("/Items", query.merging([
                "startIndex": String(start), "limit": String(size), "enableTotalRecordCount": "false",
            ]) { $1 })
            let items = transform(page.Items)
            if !items.isEmpty {
                try await yield(items)
            }
            if page.Items.count < size { break }
            start += size
        }
    }
}

/// Bounded FIFO channel providing true end-to-end backpressure between network producers and SQLite consumers.
private final class BoundedPageChannel<Element: Sendable>: Sendable {
    private struct State {
        var buffer: [Element] = []
        var finished = false
        var error: Error?
        var cancelled = false
        var consumer: CheckedContinuation<Element?, Error>?
        var producers: [(Element, CheckedContinuation<Void, Error>)] = []
    }

    private let capacity: Int
    private let state = Mutex(State())

    init(capacity: Int) { self.capacity = max(1, capacity) }

    private enum SendAction {
        case resumeProducer
        case deliver(CheckedContinuation<Element?, Error>)
        case fail(Error)
        case wait
    }

    private enum NextAction {
        case pop(Element, CheckedContinuation<Void, Error>?)
        case finish(Error?)
        case wait
    }

    func send(_ element: Element) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let action = state.withLock { s -> SendAction in
                if s.cancelled || s.finished { return .fail(CancellationError()) }
                if let consumer = s.consumer {
                    s.consumer = nil
                    return .deliver(consumer)
                }
                if s.buffer.count < capacity {
                    s.buffer.append(element)
                    return .resumeProducer
                }
                s.producers.append((element, continuation))
                return .wait
            }
            switch action {
            case .resumeProducer:
                continuation.resume()
            case .deliver(let consumer):
                consumer.resume(returning: element)
                continuation.resume()
            case .fail(let err):
                continuation.resume(throwing: err)
            case .wait:
                break
            }
        }
    }

    func next() async throws -> Element? {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Element?, Error>) in
            let action = state.withLock { s -> NextAction in
                if !s.buffer.isEmpty {
                    let first = s.buffer.removeFirst()
                    var wakeProducer: CheckedContinuation<Void, Error>?
                    if !s.producers.isEmpty {
                        let (queued, p) = s.producers.removeFirst()
                        s.buffer.append(queued)
                        wakeProducer = p
                    }
                    return .pop(first, wakeProducer)
                }
                if !s.producers.isEmpty {
                    let (queued, p) = s.producers.removeFirst()
                    return .pop(queued, p)
                }
                if s.finished || s.cancelled {
                    return .finish(s.error)
                }
                s.consumer = continuation
                return .wait
            }
            switch action {
            case .pop(let value, let wakeProducer):
                wakeProducer?.resume()
                continuation.resume(returning: value)
            case .finish(let err):
                if let err { continuation.resume(throwing: err) } else { continuation.resume(returning: nil) }
            case .wait:
                break
            }
        }
    }

    func finish(throwing error: Error?) {
        let (consumer, producers) = state.withLock { s -> (CheckedContinuation<Element?, Error>?, [CheckedContinuation<Void, Error>]) in
            s.finished = true
            if s.error == nil { s.error = error }
            let c = s.buffer.isEmpty ? s.consumer : nil
            if c != nil { s.consumer = nil }
            let p = s.producers.map(\.1)
            s.producers.removeAll()
            return (c, p)
        }
        for p in producers { p.resume(throwing: CancellationError()) }
        if let consumer {
            if let error { consumer.resume(throwing: error) } else { consumer.resume(returning: nil) }
        }
    }

    func cancel() {
        let (consumer, producers) = state.withLock { s -> (CheckedContinuation<Element?, Error>?, [CheckedContinuation<Void, Error>]) in
            s.cancelled = true
            s.buffer.removeAll()
            let c = s.consumer
            s.consumer = nil
            let p = s.producers.map(\.1)
            s.producers.removeAll()
            return (c, p)
        }
        for p in producers { p.resume(throwing: CancellationError()) }
        consumer?.resume(returning: nil)
    }
}

private extension LibraryKind {
    /// The item types the app shows from this kind of library.
    var itemTypes: [String] {
        switch self {
        case .movies: ["Movie"]
        case .shows: ["Series", "Season", "Episode"]
        }
    }
}
