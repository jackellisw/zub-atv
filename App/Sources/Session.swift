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
        watch(since: initRev)
        refreshLastSynced()
        // Watched state and resume points moved on the server; bring them into the cache.
        playback.finished = { [weak self] in self?.refresh() }
        // Pre-warm the playback engine after launch settles so first Play avoids synchronous
        // libmpv / MoltenVK initialization on @MainActor.
        playback.warmUpAfterLaunch()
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
        let store = store
        let (changedUpdates, rollbackUpdates) = await Task.detached(priority: .userInitiated) {
            let rows = (try? store.fetch(.show(show))).flatMap { $0.isEmpty ? nil : $0 } ?? [item]
            let changed = rows.markingPlayed(played, item.id, at: Date())
            let changedIDs = Set(changed.map(\.id))
            var before: [ItemID: UserData] = [:]
            before.reserveCapacity(changedIDs.count)
            for row in rows where changedIDs.contains(row.id) {
                before[row.id] = row.userData
            }
            var after: [ItemID: UserData] = [:]
            after.reserveCapacity(changed.count)
            for row in changed {
                after[row.id] = row.userData
            }
            return (after, before)
        }.value
        try await store.updateUserData(changedUpdates)
        do {
            try await server.setPlayed(played, item: item.id)
        } catch {
            try? await store.updateUserData(rollbackUpdates)
            throw error
        }
        refresh()
    }

    /// Where a page's theme song is looked for: the movie's, or the show's for the show, a season
    /// or an episode. Plex's library holds no movies, so a movie has only the server's song.
    func themeSources(for item: MediaItem) async -> [ThemeSource] {
        let store = store
        let title: MediaItem? = switch item.placement {
        case .standalone: item
        case .season(let series, _):
            await Task.detached(priority: .utility) { try? store.fetch(.item(series)) }.value
        case .episode(let episode):
            await Task.detached(priority: .utility) { try? store.fetch(.item(episode.seriesID)) }.value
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
        let sync = sync
        Task { await sync.cancel() }
        playback.close()
        home.close()
        seerr.close()
        discover.close()
    }

    private func watch(since revision: UInt64) {
        let libraryUpdates = store.observeChanges(to: .libraries, initial: libraries, since: revision)
        watchers.append(Task { [weak self] in
            do {
                for try await libraries in libraryUpdates {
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
        if case .syncing = syncState, case .idle = state { refreshLastSynced() }
        syncState = state
        if case .failed(let error) = state, (error as? MediaBrowserError) == .unauthorized { onUnauthorized() }
    }

    private func refreshLastSynced() {
        let store = store
        Task { [weak self] in
            let date = await Task.detached(priority: .utility) {
                try? store.fetch(.latestSync)
            }.value
            if self?.lastSynced != date { self?.lastSynced = date }
        }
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

/// Per-row observable state so updating one Home row (e.g. Next Up) never invalidates other rows.
@Observable @MainActor
final class HomeRowState {
    var items: [MediaItem] = []
    var recentlyAddedCards: [RecentlyAdded] = []
    var isEmpty: Bool { items.isEmpty }
}

/// Home's rows and their items. Cache rows are read once up front, so the first
/// frame has content, then follow the store. Next Up shows the last server
/// answer, kept in a small file, until a fresh one arrives.
@Observable @MainActor
final class HomeModel {
    private(set) var rows: [HomeRow] = []
    private(set) var hasContent = false
    /// Non-observed storage of per-row observable boxes; views subscribe only to the rows they show.
    @ObservationIgnored private var rowStates: [HomeRow: HomeRowState] = [:]
    /// Cached lookup table for `rows(in:)` so SwiftUI body passes don't rebuild a dictionary each frame.
    @ObservationIgnored private var rowsByID: [HomeRowID: HomeRow] = [:]
    @ObservationIgnored private var rowIDs: [HomeRowID] = []

    private let store: LibraryStore
    private let server: any MediaServer
    private let nextUpFile: URL
    @ObservationIgnored private var observations: [HomeRow: Task<Void, Never>] = [:]

    init(store: LibraryStore, server: any MediaServer, nextUpFile: URL, libraries: [Library]) {
        self.store = store
        self.server = server
        self.nextUpFile = nextUpFile
        if let saved = (try? Data(contentsOf: nextUpFile)).flatMap({ try? JSONDecoder().decode([MediaItem].self, from: $0) }) {
            setItems(saved, for: .nextUp)
        }
        setLibraries(libraries)
    }

    func state(for row: HomeRow) -> HomeRowState {
        if let existing = rowStates[row] { return existing }
        let created = HomeRowState()
        rowStates[row] = created
        return created
    }

    /// Convenience snapshot of items by row for callers outside row-scoped views (e.g. initial backdrop).
    var items: [HomeRow: [MediaItem]] {
        var result: [HomeRow: [MediaItem]] = [:]
        for (row, state) in rowStates { result[row] = state.items }
        return result
    }

    func setLibraries(_ libraries: [Library]) {
        let newRows = HomeRow.standard(for: libraries)
        rows = newRows
        rowIDs = newRows.map(\.lookID)
        rowsByID = Dictionary(uniqueKeysWithValues: newRows.map { ($0.lookID, $0) })
        for (row, observation) in observations where !newRows.contains(row) {
            observation.cancel()
            observations[row] = nil
            rowStates[row] = nil
        }
        let pending: [(HomeRow, LibraryQuery<[MediaItem]>)] = newRows.compactMap { row in
            guard observations[row] == nil, let query = row.query else { return nil }
            return (row, query)
        }
        guard !pending.isEmpty else {
            recomputeHasContent()
            return
        }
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
                    for try await value in updates {
                        self?.setItems(value, for: row)
                    }
                } catch {}
            }
        }
        recomputeHasContent()
    }

    private func setItems(_ value: [MediaItem], for row: HomeRow) {
        let box = state(for: row)
        box.items = value
        if row == .recentlyAdded {
            box.recentlyAddedCards = RecentlyAdded.group(value, limit: 20)
        }
        recomputeHasContent()
    }

    private func recomputeHasContent() {
        let nonEmpty = rowStates.values.contains { !$0.items.isEmpty }
        if hasContent != nonEmpty { hasContent = nonEmpty }
    }

    func refreshNextUp() async {
        guard let fresh = try? await server.nextUp() else { return }
        let box = state(for: .nextUp)
        guard fresh != box.items else { return }
        box.items = fresh
        recomputeHasContent()
        let file = nextUpFile
        Task.detached(priority: .utility) {
            try? JSONEncoder().encode(fresh).write(to: file, options: .atomic)
        }
    }

    var isEmpty: Bool { !hasContent }

    /// The rows `layout` shows, in its order.
    func rows(in layout: HomeLayout) -> [HomeRow] {
        layout.visible(rowIDs).compactMap { rowsByID[$0] }
    }

    func close() {
        for observation in observations.values { observation.cancel() }
    }
}
