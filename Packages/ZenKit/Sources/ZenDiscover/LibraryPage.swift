import SeerrKit
import ZenCore

// A movie or TV library's own page: its newest titles and what is part-watched, then TMDB's
// lists for the library's media type through Seerr, then the way into the full grid.

/// One row on a library's page.
public enum LibrarySection: Hashable, Sendable {
    /// The library's newest titles, from the cache.
    case recentlyAdded
    /// What is part-watched in this library.
    case continueWatching
    /// A TMDB list of the library's media type.
    case discover(DiscoverRow)
    /// Opens the full grid.
    case all

    /// The page's rows top to bottom, before empty and repeated rows are hidden. TMDB rows need
    /// a Seerr sign-in; `region` decides which titles count as on a streaming service.
    public static func page(for kind: LibraryKind, region: String, discovers: Bool) -> [LibrarySection] {
        let type: MediaType = kind == .movies ? .movie : .tv
        let tmdb: [DiscoverRow] = [.trending(type), .popular(type)]
            + WatchProvider.featured.map { .popularOn(type, $0, region: region) }
        return [.recentlyAdded, .continueWatching] + (discovers ? tmdb.map(Self.discover) : []) + [.all]
    }

    /// The rows worth showing: library rows with items, and TMDB rows whose first page came back
    /// with titles not mostly shown in a TMDB row above. A TMDB row still loading stays hidden.
    /// Only first pages are compared, so later pages never hide a row already on screen.
    /// - Parameters:
    ///   - filled: the library rows that have items.
    ///   - titles: each loaded TMDB row's titles so far.
    public static func shown(_ sections: [LibrarySection], filled: Set<LibrarySection>, titles: [DiscoverRow: [DiscoverTitle]]) -> [LibrarySection] {
        var above: Set<String> = []
        return sections.filter { section in
            switch section {
            case .all: return true
            case .recentlyAdded, .continueWatching: return filled.contains(section)
            case .discover(let row):
                let first = (titles[row] ?? []).prefix(firstPage).map(\.id)
                let repeated = first.count { above.contains($0) }
                guard !first.isEmpty, repeated * 2 <= first.count else { return false }
                above.formUnion(first)
                return true
            }
        }
    }

    /// Titles on one page of a TMDB list.
    static let firstPage = 20
}

extension WatchProvider {
    public static let netflix = WatchProvider(id: 8, name: "Netflix")
    public static let appleTV = WatchProvider(id: 350, name: "Apple TV+")
    /// TMDB lists it as "HBO Max" since the 2025 rename back from "Max".
    public static let hboMax = WatchProvider(id: 1899, name: "HBO Max")
    public static let disney = WatchProvider(id: 337, name: "Disney+")
    public static let primeVideo = WatchProvider(id: 9, name: "Prime Video")
    public static let paramount = WatchProvider(id: 531, name: "Paramount+")

    /// The services a library's page has a "Popular on" row for, in its order.
    public static let featured: [WatchProvider] = [.netflix, .appleTV, .hboMax, .disney, .primeVideo, .paramount]
}
