import AddonKit
import EmbyKit
import Foundation
import JellyfinKit
import Observation
import SeerrKit
import ZenCache
import ZenCore
import ZenLook

/// A signed-in account and everything that serves it. Building one reads only
/// the cache, so Home renders at once; `refresh()` then syncs in the background.
@Observable @MainActor
final class Session {
    let account: Account
    let server: any MediaServer
    let store: LibraryStore
    let sync: LibrarySync
    let artwork: ArtworkCache
    let themes: ThemeMusic
    let playback: PlaybackCoordinator
    let home: HomeModel
    let extras: DetailsExtras
    let hero: HeroModel

    // Titles beyond the server: Seerr (Discover, requests) and Stremio addons.
    static let addonProgressKey = "addonProgress"
    /// The one store addon progress goes through: the player writes it, title pages read it.
    let addonProgress: AddonProgressStore
    let seerr: SeerrAccount
    let addons: AddonLibrary
    let discover: DiscoverModel

    private(set) var libraries: [Library]
    private(set) var syncState: SyncState = .idle
    private(set) var lastSynced: Date?

    @ObservationIgnored var onUnauthorized: () -> Void = {}
    /// TVDB ids Seerr gave for library shows that have only a TMDB id, by TMDB id; nil when TMDB has none.
    @ObservationIgnored private var tvdbIDs: [Int: String?] = [:]
    @ObservationIgnored private var watchers: [Task<Void, Never>] = []
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var refreshAgain = false

    init(account: Account, device: ClientDevice) throws {
        let directory = CacheDirectory(account: account.key)
        let server: any MediaServer = switch account.kind {
        case .jellyfin: JellyfinServer(account: account, device: device)
        case .emby: EmbyServer(account: account, device: device)
        case .plex: throw MediaBrowserError.wrongServer(account.baseURL)
        }
        let store = try LibraryStore(directory: directory)
        self.account = account
        self.server = server
        self.store = store
        sync = LibrarySync(server: server, store: store)
        artwork = ArtworkCache(directory: directory, server: server)
        addonProgress = AddonProgressStore(backing: UserDefaults.standard, key: Self.addonProgressKey)
        let themes = ThemeMusic(cache: ThemeSongCache(directory: directory, server: server))
        self.themes = themes
        playback = PlaybackCoordinator(server: server, store: store, addonProgress: addonProgress, themes: themes)
        extras = DetailsExtras(server: server)
        var approve: (@Sendable (String) async throws -> Void)?
        if let jellyfin = server as? JellyfinServer {
            approve = { code in try await jellyfin.authorizeQuickConnect(code: code) }
        }
        seerr = SeerrAccount(account: account, approve: approve)
        addons = AddonLibrary(account: account)
        discover = DiscoverModel(store: store)
        let initRev = store.currentRevision
        let libraries = (try? store.fetch(.libraries)) ?? []
        self.libraries = libraries
        home = HomeModel(store: store, server: server, nextUpFile: directory.root.appending(path: "next-up.json"), libraries: libraries)
        hero = HeroModel(store: store, file: directory.root.appending(path: "hero.json"))
        lastSynced = latestSync()
        watch(since: initRev)
        // Watched state and resume points moved on the server; bring them into the cache.
        playback.finished = { [weak self] in self?.refresh() }
    }

    /// Syncs the library and Next Up, then the hero banner. Runs on launch, on return to the
    /// foreground, from Settings and after a watched-state change. A call while one runs queues
    /// one more, since the running sync may have read the server before the change.
    func refresh() {
        guard refreshing == nil else { refreshAgain = true; return }
        refreshing = Task {
            repeat {
                refreshAgain = false
                async let library: Void? = try? sync.sync()
                async let nextUp: Void = home.refreshNextUp()
                _ = await (library, nextUp)
                // After the sync, so a trending title the server just got opens the server's copy.
                await hero.refresh(from: seerr, region: discover.region)
            } while refreshAgain
            refreshing = nil
        }
    }

    /// Marks a movie, an episode, a season or a whole series watched or unwatched. The cache
    /// changes first, with the show's counts worked out the way the server will, so every page
    /// shows it at once; then the server, then a sync that brings in the server's own values.
    /// A failed call puts the rows back.
    func setPlayed(_ played: Bool, _ item: MediaItem) async throws {
        let show: ItemID = switch item.placement {
        case .standalone: item.id
        case .season(let series, _): series
        case .episode(let episode): episode.seriesID
        }
        let rows = (try? store.fetch(.show(show))).flatMap { $0.isEmpty ? nil : $0 } ?? [item]
        let changed = rows.markingPlayed(played, item.id, at: Date())
        let before = rows.filter { row in changed.contains { $0.id == row.id } }
        try await store.upsert(changed)
        do {
            try await server.setPlayed(played, item: item.id)
        } catch {
            try? await store.upsert(before)
            throw error
        }
        refresh()
    }

    /// Where a page's theme song is looked for: the movie's, or the show's for the show, a season
    /// or an episode. Plex's library holds no movies, so a movie has only the server's song.
    func themeSources(for item: MediaItem) async -> [ThemeSource] {
        let title: MediaItem? = switch item.placement {
        case .standalone: item
        case .season(let series, _): try? store.fetch(.item(series))
        case .episode(let episode): try? store.fetch(.item(episode.seriesID))
        }
        guard let title else { return [] }
        return ThemeSource.lookup(title: title.id, tvdbID: title.kind == .series ? await tvdbID(of: title) : nil)
    }

    /// A show with only a TMDB id asks Seerr for its TVDB id, when signed in.
    private func tvdbID(of show: MediaItem) async -> String? {
        if let id = show.tvdbID { return id }
        guard let tmdbID = show.tmdbID.flatMap(Int.init), seerr.client != nil else { return nil }
        if let known = tvdbIDs[tmdbID] { return known }
        guard let details = try? await seerr.call({ try await $0.details(.tv, tmdbID: tmdbID) }) else { return nil }
        let id = details.tvdbID.map(String.init)
        tvdbIDs[tmdbID] = id
        return id
    }

    func close() {
        for watcher in watchers { watcher.cancel() }
        refreshing?.cancel()
        playback.close()
        home.close()
        seerr.close()
        discover.close()
    }

    private func watch(since revision: UInt64) {
        let libraryUpdates = store.observeChanges(to: .libraries, initial: libraries, since: revision)
        watchers.append(Task { [weak self] in
            do {
                for try await libraries in libraryUpdates where libraries != self?.libraries {
                    self?.libraries = libraries
                    self?.home.setLibraries(libraries)
                }
            } catch {}
        })
        let sync = sync
        watchers.append(Task { [weak self] in
            for await state in await sync.states() {
                self?.syncChanged(state)
            }
        })
    }

    private func syncChanged(_ state: SyncState) {
        if case .syncing = syncState, case .idle = state { lastSynced = latestSync() }
        syncState = state
        if case .failed(let error) = state, (error as? MediaBrowserError) == .unauthorized { onUnauthorized() }
    }

    private func latestSync() -> Date? {
        libraries.compactMap { try? store.fetch(.lastSynced($0.id)) }.max()
    }
}

/// One row on Home. Rows are data so presets can reorder and hide them.
enum HomeRow: Hashable, Identifiable {
    /// The banner of trending titles; its titles come from `HeroModel`, not the cache.
    case hero
    case continueWatching
    case nextUp
    case recentlyAdded
    case library(Library)

    var id: Self { self }

    static func standard(for libraries: [Library]) -> [HomeRow] {
        [.hero, .continueWatching, .nextUp, .recentlyAdded] + libraries.map(HomeRow.library)
    }

    /// How a preset names this row.
    var lookID: HomeRowID {
        switch self {
        case .hero: .hero
        case .continueWatching: .continueWatching
        case .nextUp: .nextUp
        case .recentlyAdded: .recentlyAdded
        case .library(let library): .library(library.id)
        }
    }

    var title: String {
        switch self {
        case .hero: "Featured"
        case .continueWatching: "Continue Watching"
        case .nextUp: "Next Up"
        case .recentlyAdded: "Recently Added"
        case .library(let library): library.name
        }
    }

    /// The cache query behind the row. Next Up comes from the server instead.
    /// Recently Added reads more than it shows, because a show's new episodes fold into one card.
    var query: LibraryQuery<[MediaItem]>? {
        switch self {
        case .continueWatching: .continueWatching(limit: 20)
        case .recentlyAdded: .recentlyAdded(limit: 100)
        case .library(let library): .items(in: library, sortedBy: .dateAdded, page: 0..<20)
        case .nextUp, .hero: nil
        }
    }
}

/// Home's rows and their items. Cache rows are read once up front, so the first
/// frame has content, then follow the store. Next Up shows the last server
/// answer, kept in a small file, until a fresh one arrives.
@Observable @MainActor
final class HomeModel {
    private(set) var rows: [HomeRow] = []
    private(set) var items: [HomeRow: [MediaItem]] = [:]
    /// Pre-grouped Recently Added cards so SwiftUI never recomputes grouping on every body pass.
    private(set) var recentlyAddedCards: [RecentlyAdded] = []

    private let store: LibraryStore
    private let server: any MediaServer
    private let nextUpFile: URL
    @ObservationIgnored private var observations: [HomeRow: Task<Void, Never>] = [:]

    init(store: LibraryStore, server: any MediaServer, nextUpFile: URL, libraries: [Library]) {
        self.store = store
        self.server = server
        self.nextUpFile = nextUpFile
        items[.nextUp] = (try? Data(contentsOf: nextUpFile)).flatMap { try? JSONDecoder().decode([MediaItem].self, from: $0) }
        setLibraries(libraries)
    }

    func setLibraries(_ libraries: [Library]) {
        rows = HomeRow.standard(for: libraries)
        for (row, observation) in observations where !rows.contains(row) {
            observation.cancel()
            observations[row] = nil
            items[row] = nil
            if row == .recentlyAdded { recentlyAddedCards = [] }
        }
        let pending: [(HomeRow, LibraryQuery<[MediaItem]>)] = rows.compactMap { row in
            guard observations[row] == nil, let query = row.query else { return nil }
            return (row, query)
        }
        guard !pending.isEmpty else { return }
        // Batch every initial Home row fetch into one SQLite read transaction, then observe
        // only subsequent changes (skipping duplicate initial reads).
        let rev = store.currentRevision
        let initial = (try? store.fetchBatch(pending)) ?? [:]
        for (row, query) in pending {
            let value = initial[row] ?? []
            setItems(value, for: row)
            let updates = store.observeChanges(to: query, initial: value, since: rev)
            observations[row] = Task { [weak self] in
                do {
                    for try await value in updates where value != self?.items[row] {
                        self?.setItems(value, for: row)
                    }
                } catch {}
            }
        }
    }

    private func setItems(_ value: [MediaItem], for row: HomeRow) {
        items[row] = value
        if row == .recentlyAdded {
            recentlyAddedCards = RecentlyAdded.group(value, limit: 20)
        }
    }

    func refreshNextUp() async {
        guard let fresh = try? await server.nextUp() else { return }
        if fresh != items[.nextUp] { items[.nextUp] = fresh }
        try? JSONEncoder().encode(fresh).write(to: nextUpFile, options: .atomic)
    }

    var isEmpty: Bool { items.values.allSatisfy(\.isEmpty) }

    /// The rows `layout` shows, in its order.
    func rows(in layout: HomeLayout) -> [HomeRow] {
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.lookID, $0) })
        return layout.visible(rows.map(\.lookID)).compactMap { byID[$0] }
    }

    func close() {
        for observation in observations.values { observation.cancel() }
    }
}
