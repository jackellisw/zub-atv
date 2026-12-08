import Foundation
import Observation
import SeerrKit
import ZenCache
import ZenCore
import ZenDiscover

/// Discover's rows, fetched a page at a time as they scroll, and the index that says which
/// TMDB titles the server already has (Search uses it too).
@Observable @MainActor
final class DiscoverModel {
    static let rows: [DiscoverRow] = [.trending, .popularMovies, .popularTV, .upcomingMovies]

    /// Follows the cache, so a title the server just got stops offering addon streams.
    private(set) var onServer: [TMDBKey: ItemID]
    private(set) var pages: [DiscoverRow: RowPages] = [:]
    private(set) var failure: String?

    @ObservationIgnored private var loading: Set<DiscoverRow> = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadedFor: SeerrSession?
    @ObservationIgnored private var watcher: Task<Void, Never>?

    init(store: LibraryStore) {
        onServer = (try? store.fetch(.byTMDB)) ?? [:]
        let updates = store.observe(.byTMDB)
        watcher = Task { [weak self] in
            do {
                for try await index in updates where index != self?.onServer { self?.onServer = index }
            } catch {}
        }
    }

    /// Fetches the row's next page, unless one is on its way or the row has no more.
    func loadMore(_ row: DiscoverRow, from seerr: SeerrAccount) async {
        guard let next = (pages[row] ?? RowPages()).nextPage, !loading.contains(row) else { return }
        let generation = generation
        loading.insert(row)
        defer { if generation == self.generation { loading.remove(row) } }
        do {
            let page = try await seerr.call { try await $0.discover(row, page: next) }
            guard generation == self.generation else { return }
            pages[row, default: RowPages()].append(page)
            failure = nil
        } catch {
            guard generation == self.generation else { return }
            failure = SeerrAccount.describe(error)
        }
    }

    /// Fetches the first page of each row not yet shown. Rows from another Seerr sign-in start over.
    func load(from seerr: SeerrAccount) {
        let session = seerr.client?.session
        if session != loadedFor {
            generation += 1
            loading = []
            pages = [:]
            failure = nil
            loadedFor = session
        }
        for row in Self.rows where pages[row] == nil {
            Task { await loadMore(row, from: seerr) }
        }
    }

    func close() {
        watcher?.cancel()
    }
}

extension DiscoverRow {
    var title: String {
        switch self {
        case .trending: "Trending"
        case .popularMovies: "Popular Movies"
        case .popularTV: "Popular TV"
        case .upcomingMovies: "Upcoming"
        }
    }
}
