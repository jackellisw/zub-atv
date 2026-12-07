import Foundation
import Testing
@testable import AddonKit

private let matrix = ContentID.movie(imdb: "tt0133093")
private let pilot = ContentID.episode(imdb: "tt0903747", season: 1, episode: 1)
private let day = Date(timeIntervalSince1970: 1_800_000_000)

@Test func progressSurvivesARelaunch() {
    let backing = MemoryStore()
    AddonProgressStore(backing: backing).record(position: 600, duration: 8160, for: matrix, at: day)
    let reopened = AddonProgressStore(backing: backing)
    #expect(reopened.progress(for: matrix) == AddonProgress(position: 600, duration: 8160, updated: day, watched: false))
    #expect(reopened.progress(for: pilot) == nil)
}

@Test func nearTheEndCountsAsWatched() {
    let store = AddonProgressStore(backing: MemoryStore())
    store.record(position: 7400, duration: 8160, for: matrix, at: day)
    #expect(store.progress(for: matrix)?.watched == true)
    #expect(store.progress(for: matrix)?.isInProgress == false)

    // Rewatching saves the new position and keeps the title watched.
    store.record(position: 300, duration: 8160, for: matrix, at: day + 60)
    #expect(store.progress(for: matrix) == AddonProgress(position: 300, duration: 8160, updated: day + 60, watched: true))
}

@Test func markingUnwatchedClearsTheFlagAndPosition() {
    let store = AddonProgressStore(backing: MemoryStore())
    store.record(position: 1200, duration: 2700, for: pilot, at: day)
    store.setWatched(true, for: pilot, at: day + 1)
    #expect(store.progress(for: pilot) == AddonProgress(position: 0, duration: 2700, updated: day + 1, watched: true))
    store.setWatched(false, for: pilot, at: day + 2)
    #expect(store.progress(for: pilot) == AddonProgress(position: 0, duration: 2700, updated: day + 2, watched: false))
}

@Test func recentIsNewestFirst() {
    let store = AddonProgressStore(backing: MemoryStore())
    store.record(position: 10, duration: 100, for: matrix, at: day)
    store.record(position: 10, duration: 100, for: pilot, at: day + 10)
    #expect(store.recent.map(\.content) == [pilot, matrix])
}

@Test func storeKeepsOnlyTheNewestEntriesAndFitsTheBudget() throws {
    let backing = MemoryStore()
    let store = AddonProgressStore(backing: backing, limit: 500)
    for n in 0..<600 {
        let id = ContentID.episode(imdb: "tt\(9_000_000 + n)", season: n % 20 + 1, episode: n % 30 + 1)
        store.record(position: Double(n) * 13.7, duration: 2712.5, for: id, at: day + Double(n))
    }
    let reopened = AddonProgressStore(backing: backing, limit: 500)
    #expect(reopened.recent.count == 500)
    #expect(reopened.progress(for: .episode(imdb: "tt9000000", season: 1, episode: 1)) == nil) // oldest, dropped
    #expect(reopened.progress(for: .episode(imdb: "tt9000599", season: 20, episode: 30)) != nil) // newest, kept
    #expect(reopened.recent.last?.progress.updated == day + 100)
    // tvOS guarantees about 500 KB of UserDefaults for everything; this blob must stay a small share of it.
    let bytes = try #require(backing.data(forKey: "addonProgress")).count
    #expect(bytes < 64_000, "500 entries took \(bytes) bytes")
}

@Test func unreadableSavedDataStartsEmpty() {
    let backing = MemoryStore()
    backing.setData(Data("not json".utf8), forKey: "addonProgress")
    let store = AddonProgressStore(backing: backing)
    #expect(store.recent.isEmpty)
    store.record(position: 5, duration: 100, for: matrix, at: day)
    #expect(AddonProgressStore(backing: backing).progress(for: matrix)?.position == 5)
}
