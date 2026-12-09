import Foundation
import SeerrKit
import ZenCache
import ZenCore

// Home's hero banner: a few titles with full-bleed artwork that take turns. What is trending
// on TMDB (through Seerr) while Seerr is signed in, else what the library added last, so the
// banner has something to show whenever the library has backdrops.

/// One title in the hero banner, ready to draw and to open.
public struct HeroItem: Hashable, Codable, Sendable, Identifiable {
    public enum Destination: Hashable, Codable, Sendable {
        /// The server's copy: its details page.
        case library(ItemID)
        /// A title the server lacks: the Discover title page.
        case discover(DiscoverTitle)
    }

    public enum Artwork: Hashable, Codable, Sendable {
        /// From the media server, through the artwork cache.
        case server(ImageRef)
        case remote(URL)
    }

    public var title: String
    public var year: Int?
    public var mediaType: MediaType
    public var overview: String
    public var backdrop: Artwork
    /// The server's logo. TMDB lists carry none.
    public var logo: ImageRef?
    /// Out of 10: the server's community rating, else TMDB's.
    public var rating: Double?
    /// "In Library" for a trending title the server has, else Seerr's status. The library's
    /// own titles, shown when nothing is trending, have none.
    public var badge: TitleBadge?
    public var destination: Destination
    // Added after banners were first saved, so optional: a saved banner still opens.
    public var genre: String?
    /// The certificate, such as "PG-13" or "GB-15".
    public var officialRating: String?
    /// The critics' score out of 100: the server's, or Rotten Tomatoes' through Seerr.
    public var criticRating: Double?
    /// TMDB's score out of 10 when `rating` is the server's own, so both can show.
    public var tmdbRating: Double?
    /// IMDb's score out of 10, through Seerr, for a title the server lacks.
    public var imdbRating: Double?

    public var id: String {
        switch destination {
        case .library(let id): "library-\(id.rawValue)"
        case .discover(let title): title.id
        }
    }
}

/// What Seerr said when asked what is trending.
public enum TrendingAnswer: Sendable {
    case titles([DiscoverTitle])
    /// Seerr is signed in but did not answer.
    case failed
    case signedOut
}

extension HeroItem {
    /// How many titles the banner takes turns with.
    public static let limit = 8

    /// What the banner shows after asking Seerr: the trending titles when any has a backdrop,
    /// else the library's newest. A failed request keeps what is showing, so a Seerr that is
    /// down for a moment does not swap the banner's titles.
    public static func list(
        after answer: TrendingAnswer, showing current: [HeroItem],
        onServer: [TMDBKey: ItemID], library: (ItemID) -> MediaItem?, recent: () -> [MediaItem]
    ) -> [HeroItem] {
        switch answer {
        case .titles(let titles):
            let trending = trending(titles, onServer: onServer, library: library)
            if !trending.isEmpty { return trending }
        case .failed:
            if !current.isEmpty { return current }
        case .signedOut:
            break
        }
        return recentlyAdded(recent(), library: library)
    }

    /// Trending titles that are out and have a backdrop, in TMDB's order. A title the server has (by TMDB
    /// id, as Discover tells) opens the server's copy and wears its backdrop and logo, which
    /// are sharper than TMDB's and already cached.
    public static func trending(_ titles: [DiscoverTitle], onServer: [TMDBKey: ItemID], library: (ItemID) -> MediaItem?) -> [HeroItem] {
        var items: [HeroItem] = []
        for title in titles where items.count < limit {
            let onServer = onServer[title.tmdbKey].flatMap(library)
            // Upcoming titles stay out of the banner; the server's copy is out by definition.
            guard onServer != nil || title.isReleased() else { continue }
            if let item = onServer.map({ HeroItem(server: $0, trending: title) }) ?? HeroItem(title) {
                items.append(item)
            }
        }
        return items
    }

    /// The library's newest movies and shows that have a backdrop. `recent` is movies and
    /// episodes, newest first, as Home's Recently Added reads them; an episode stands for its
    /// show, which `library` looks up.
    public static func recentlyAdded(_ recent: [MediaItem], library: (ItemID) -> MediaItem?) -> [HeroItem] {
        var seen: Set<ItemID> = []
        var items: [HeroItem] = []
        for item in recent where items.count < limit {
            let id = item.episode?.seriesID ?? item.id
            guard seen.insert(id).inserted else { continue }
            let title = item.episode == nil ? item : library(id)
            if let hero = title.flatMap({ HeroItem(server: $0, trending: nil) }) { items.append(hero) }
        }
        return items
    }

    /// The server's copy, with what TMDB knows filling its gaps. Nil without a backdrop from either.
    private init?(server item: MediaItem, trending title: DiscoverTitle?) {
        guard let backdrop = item.backdropRef.map(Artwork.server) ?? title?.backdrop.map(Self.artwork) else { return nil }
        let overview = item.overview ?? ""
        self.init(
            title: item.name, year: item.year ?? title?.year, mediaType: item.kind == .series ? .tv : .movie,
            overview: overview.isEmpty ? title?.overview ?? "" : overview,
            backdrop: backdrop, logo: item.logoRef, rating: item.communityRating ?? title?.rating,
            badge: title == nil ? nil : .onServer, destination: .library(item.id),
            genre: item.genres.first ?? title?.genre, officialRating: item.officialRating, criticRating: item.criticRating,
            tmdbRating: item.communityRating == nil ? nil : title?.rating
        )
    }

    private init?(_ title: DiscoverTitle) {
        guard let backdrop = title.backdrop else { return nil }
        self.init(
            title: title.title, year: title.year, mediaType: title.mediaType, overview: title.overview,
            backdrop: Self.artwork(backdrop), logo: nil, rating: title.rating,
            badge: TitleBadge(title.availability), destination: .discover(title), genre: title.genre
        )
    }

    /// The trending title the server lacks, which the trending list alone describes thinly.
    public var discoverTitle: DiscoverTitle? {
        if case .discover(let title) = destination { title } else { nil }
    }

    /// What Seerr's details and ratings add to a title the server lacks, as the server says
    /// about its own: the genre, the certificate (the first of `regions` that has one), and the
    /// critics' and IMDb's scores. What Seerr left out stays as it was.
    public func adding(details: TitleDetails?, ratings: TitleRatings?, regions: [String]) -> HeroItem {
        var item = self
        item.genre = details?.genres.first ?? genre
        item.officialRating = details?.certificate(in: regions) ?? officialRating
        item.criticRating = ratings?.critics ?? criticRating
        item.imdbRating = ratings?.imdb ?? imdbRating
        return item
    }

    /// The facts an earlier list found for the same title, kept while a fresh list fetches
    /// them again, so they do not blink off and on.
    public func keepingFacts(of earlier: HeroItem?) -> HeroItem {
        guard let earlier, earlier.id == id, discoverTitle != nil else { return self }
        var item = self
        item.genre = genre ?? earlier.genre
        item.officialRating = officialRating ?? earlier.officialRating
        item.criticRating = criticRating ?? earlier.criticRating
        item.imdbRating = imdbRating ?? earlier.imdbRating
        return item
    }

    /// The banner spans the screen, so TMDB's largest backdrop.
    private static func artwork(_ image: TMDBImage) -> Artwork { .remote(image.url(.original)) }
}

/// Which title the banner shows, and how it moves on: by itself every few seconds while the
/// viewer is elsewhere, with left and right while the banner has focus. Both ways wrap round.
public struct HeroCarousel: Hashable, Sendable {
    public private(set) var items: [HeroItem]
    public private(set) var index = 0
    /// The banner has focus: it holds still for the viewer.
    public var isFocused = false

    public init(items: [HeroItem] = []) {
        self.items = items
    }

    public var current: HeroItem? { items.indices.contains(index) ? items[index] : nil }

    /// The title that shows next, worth loading ahead. Nil when there is only one.
    public var upcoming: HeroItem? { items.count > 1 ? items[(index + 1) % items.count] : nil }

    /// Whether a timer should move the banner on.
    public var advancesOnItsOwn: Bool { !isFocused && items.count > 1 }

    /// The timer fired.
    public mutating func advance() {
        if advancesOnItsOwn { move(by: 1) }
    }

    /// Left (-1) or right (+1).
    public mutating func move(by offset: Int) {
        guard !items.isEmpty else { return }
        index = ((index + offset) % items.count + items.count) % items.count
    }

    /// New titles arrived. The one on screen stays if it is among them; otherwise the first shows.
    public mutating func replace(with items: [HeroItem]) {
        let shown = current?.id
        self.items = items
        index = items.firstIndex { $0.id == shown } ?? 0
    }
}
