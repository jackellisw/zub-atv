import Observation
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
        if let media, let format = details.format { formats[media] = format }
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
