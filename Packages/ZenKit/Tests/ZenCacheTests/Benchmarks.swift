import Foundation
import Testing
import ZenCache
import ZenCore

// Run with: ZEN_BENCH=1 swift test -c release --filter Benchmarks

private let enabled = ProcessInfo.processInfo.environment["ZEN_BENCH"] != nil

private func realistic(_ item: MediaItem, _ n: Int) -> MediaItem {
    var item = item
    item.overview = String(repeating: "A quiet story about people and places, told slowly. ", count: 6)
    item.year = 1990 + n % 35
    item.premiereDate = date(7000 + n)
    item.runtime = 2700
    item.officialRating = "TV-14"
    item.communityRating = 7.5
    item.genres = ["Drama", "Crime"]
    item.providerIDs = ["Imdb": "tt\(1_000_000 + n)", "Tmdb": "\(50_000 + n)", "Tvdb": "\(80_000 + n)"]
    item.images = ImageTags(tags: [.primary: UUID().uuidString, .thumb: UUID().uuidString],
                            parentTags: [.backdrop: ImageRef(item: "s", kind: .backdrop, tag: UUID().uuidString)])
    return item
}

private func benchMovies() -> [MediaItem] {
    (0..<425).map { realistic(movie(ItemID(rawValue: UUID().uuidString), "Movie \($0)", added: $0), $0) }
}

private func benchEpisodes() -> [MediaItem] {
    (0..<10_900).map { n in
        let series = ItemID(rawValue: "series-\(n / 120)"), season = ItemID(rawValue: "season-\(n / 12)")
        return realistic(episode(ItemID(rawValue: UUID().uuidString), "Episode \(n)", series: series, seriesName: "Show \(n / 120)",
                                 season: season, seasonNumber: n / 12 % 10 + 1, number: n % 12 + 1, added: n), n)
    }
}

private func ms(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1e3 }

private func summary(_ label: String, _ samples: [Duration]) {
    let sorted = samples.map(ms).sorted()
    print(String(format: "BENCH %@: median %.2f ms, min %.2f, max %.2f, n=%d", label, sorted[sorted.count / 2], sorted.first!, sorted.last!, sorted.count))
}

@Suite(.serialized, .enabled(if: enabled)) struct Benchmarks {
    @Test func bulkUpsertEpisodes() async throws {
        let episodes = benchEpisodes()
        let clock = ContinuousClock()
        var insert: [Duration] = [], update: [Duration] = [], encode: [Duration] = []
        for _ in 0..<7 {
            let store = try LibraryStore(directory: temporaryCache())
            insert.append(try await clock.measure { try await store.upsert(episodes) })
            update.append(try await clock.measure { try await store.upsert(episodes) })
            let encoder = JSONEncoder()
            encode.append(try clock.measure { for e in episodes { _ = try encoder.encode(e) } })
            #expect(try store.fetch(.episodes(of: "season-0")).count == 12)
        }
        summary("upsert 10,900 episodes into empty store", insert)
        summary("upsert 10,900 episodes over existing rows", update)
        summary("  of which JSON encode alone", encode)
    }

    @Test func launchSweepWithNoChanges() async throws {
        let server = FakeServer(libraries: [movies, shows], items: benchMovies() + benchEpisodes())
        let sync = LibrarySync(server: server, store: try LibraryStore(directory: temporaryCache()))
        try await sync.sync()
        let clock = ContinuousClock()
        var sweeps: [Duration] = []
        for _ in 0..<9 { sweeps.append(try await clock.measure { try await sync.sync() }) }
        #expect(server.fetched.isEmpty)
        summary("sweep 11,325 fingerprints, nothing changed (fake server, no network)", sweeps)
    }

    @Test func openAndReadMoviesByName() async throws {
        let directory = temporaryCache()
        let movieItems = benchMovies()
        try await LibraryStore(directory: directory).upsert(movieItems + benchEpisodes())

        let clock = ContinuousClock()
        var total: [Duration] = [], open: [Duration] = [], read: [Duration] = [], decode: [Duration] = []
        let blobs = try movieItems.map { try JSONEncoder().encode($0) }
        for _ in 0..<21 {
            var store: LibraryStore?
            var items: [MediaItem] = []
            let start = clock.now
            store = try LibraryStore(directory: directory)
            let opened = clock.now
            items = try store!.fetch(.items(in: movies, sortedBy: .name))
            let done = clock.now
            total.append(done - start); open.append(opened - start); read.append(done - opened)
            #expect(items.count == 425)
            let decoder = JSONDecoder()
            decode.append(try clock.measure { for b in blobs { _ = try decoder.decode(MediaItem.self, from: b) } })
            store = nil
        }
        print(String(format: "BENCH first open+read in process: %.2f ms", ms(total[0])))
        summary("open store + read 425 movies by name", Array(total.dropFirst()))
        summary("  open", Array(open.dropFirst()))
        summary("  read", Array(read.dropFirst()))
        summary("  of which JSON decode alone", decode)
    }
}
