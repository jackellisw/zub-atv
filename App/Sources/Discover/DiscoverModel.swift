import Foundation
import Observation
import SeerrKit
import ZenCache
import ZenCore
import ZenDiscover

/// Per-row observable page container so staggered Seerr responses only re-render that one row.
@Observable @MainActor
final class DiscoverRowState {
    var pages = RowPages()
}

/// TMDB rows for Discover and the library pages, fetched a page at a time as they scroll, and
/// the index that says which TMDB titles the server already has (Search uses it too).
@Observable @MainActor
final class DiscoverModel {
    static let rows: [DiscoverRow] = [.trending(nil), .popular(.movie), .popular(.tv), .upcomingMovies]
    static let regionKey = "watchRegion"
    /// The owner is in the UK.
    static let defaultRegion = "GB"

    /// Follows the cache, so a title the server just got stops offering addon streams.
    private(set) var onServer: [TMDBKey: ItemID] = [:]
    private(set) var failure: String?
    /// Where "Popular on Netflix" and the like look: an ISO 3166-1 code, set in Settings → Requests.
    var region: String {
        didSet { UserDefaults.standard.set(region, forKey: Self.regionKey) }
    }

    @ObservationIgnored private var rowStates: [DiscoverRow: DiscoverRowState] = [:]
    @ObservationIgnored private var loading: Set<DiscoverRow> = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadedFor: SeerrSession?
    @ObservationIgnored private var watcher: Task<Void, Never>?

    init(store: LibraryStore) {
        region = UserDefaults.standard.string(forKey: Self.regionKey) ?? Self.defaultRegion
        // Load the full-library TMDB index off @MainActor so cold launch never scans the DB before Home renders.
        watcher = Task { [weak self] in
            let snapshot = await Task.detached(priority: .userInitiated) {
                try? store.snapshot(.byTMDB)
            }.value
            guard !Task.isCancelled, let self else { return }
            let initial = snapshot?.value ?? [:]
            if !initial.isEmpty { self.onServer = initial }
            let updates = store.observeChanges(to: .byTMDB, initial: initial, since: snapshot?.revision ?? store.currentRevision)
            do {
                for try await index in updates {
                    self.onServer = index
                }
            } catch {}
        }
    }

    func state(for row: DiscoverRow) -> DiscoverRowState {
        if let existing = rowStates[row] { return existing }
        let created = DiscoverRowState()
        rowStates[row] = created
        return created
    }

    /// Fetches the row's next page, unless one is on its way or the row has no more.
    func loadMore(_ row: DiscoverRow, from seerr: SeerrAccount) async {
        let box = state(for: row)
        guard let next = box.pages.nextPage, !loading.contains(row) else { return }
        let generation = generation
        loading.insert(row)
        defer { if generation == self.generation { loading.remove(row) } }
        do {
            let page = try await seerr.call { try await $0.discover(row, page: next) }
            guard generation == self.generation else { return }
            box.pages.append(page)
            failure = nil
        } catch {
            guard generation == self.generation else { return }
            failure = SeerrAccount.describe(error)
        }
    }

    /// Resets cached rows if the Seerr session changed, then fetches the first page of each row not yet loaded.
    func load(_ rows: [DiscoverRow] = rows, from seerr: SeerrAccount) {
        let session = seerr.client?.session
        if session != loadedFor {
            generation += 1
            loading = []
            for box in rowStates.values { box.pages = RowPages() }
            failure = nil
            loadedFor = session
        }
        for row in rows where state(for: row).pages.titles.isEmpty {
            Task { await loadMore(row, from: seerr) }
        }
    }

    func close() {
        watcher?.cancel()
    }
}

extension DiscoverRow {
    /// The row's name on Discover, which mixes movies and shows.
    var title: String {
        switch self {
        case .trending: "Trending"
        case .popular(.movie): "Popular Movies"
        case .popular(.tv): "Popular TV"
        case .upcomingMovies: "Upcoming"
        case .popularOn(_, let provider, _): "Popular on \(provider.name)"
        }
    }
}
