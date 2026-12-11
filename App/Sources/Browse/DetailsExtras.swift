import Observation
import SeerrKit
import ZenCore

/// What the details page fetches beyond the library cache: people, file formats, similar
/// titles and a person's titles. Kept in memory for the session, so a page opened again
/// draws them in its first frame. A failed fetch stores nothing and is retried next visit.
@Observable @MainActor
final class DetailsExtras {
    /// By the title they belong to: a series' people are the series', not an episode's.
    private(set) var people: [ItemID: [Person]] = [:]
    /// By the movie or episode whose file it describes.
    private(set) var formats: [ItemID: MediaFormat] = [:]
    /// By title, fetched with its people.
    private(set) var trailers: [ItemID: Trailers] = [:]
    /// By title, fetched with its people.
    private(set) var facts: [ItemID: TitleFacts] = [:]
    /// Seerr's scores, by title.
    private(set) var ratings: [ItemID: ExternalRatings] = [:]
    private(set) var similar: [ItemID: [MediaItem]] = [:]
    /// By person.
    private(set) var titles: [ItemID: [MediaItem]] = [:]

    private let server: any MediaServer

    init(server: any MediaServer) {
        self.server = server
    }

    /// People and trailers of `item` and the format of `media`, in one request, unless all are known.
    func loadDetails(item: ItemID, media: ItemID?) async {
        let needsFormat = media.map { formats[$0] == nil } ?? false
        guard people[item] == nil || needsFormat,
              let details = try? await server.details(for: item, media: media) else { return }
        people[item] = details.people
        trailers[item] = details.trailers
        facts[item] = details.facts
        if let media, let format = details.format { formats[media] = format }
    }

    /// Seerr's scores for a movie or show with a TMDB id, when Seerr is signed in.
    func loadRatings(for item: MediaItem, from seerr: SeerrAccount) async {
        guard ratings[item.id] == nil, item.kind != .episode, let tmdbID = item.tmdbID.flatMap(Int.init),
              let client = seerr.client else { return }
        let type: MediaType = item.kind == .movie ? .movie : .tv
        async let details = try? client.details(type, tmdbID: tmdbID)
        async let scores = try? client.ratings(type, tmdbID: tmdbID)
        let (tmdb, found) = await (details?.summary.rating, scores)
        guard tmdb != nil || found != nil else { return }
        ratings[item.id] = ExternalRatings(critics: found?.critics, audience: found?.audience, imdb: found?.imdb, tmdb: tmdb)
    }

    func loadSimilar(to item: ItemID) async {
        guard similar[item] == nil, let items = try? await server.similar(to: item) else { return }
        similar[item] = items
    }

    func loadTitles(featuring person: ItemID) async {
        guard titles[person] == nil, let items = try? await server.titles(featuring: person) else { return }
        titles[person] = items
    }
}
