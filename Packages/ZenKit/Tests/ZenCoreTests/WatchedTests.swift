import Foundation
import Testing
import ZenCore

// What the cache shows the moment a title is marked watched or unwatched, before the server's
// answer comes back through the sync. Counts follow what Jellyfin and Emby report afterwards.

private let now = Date(timeIntervalSince1970: 1_000_000)
private let earlier = Date(timeIntervalSince1970: 500_000)

private func episode(_ id: ItemID, season: ItemID, _ number: Int, _ userData: UserData = .init()) -> MediaItem {
    MediaItem(
        id: id, kind: .episode,
        placement: .episode(.init(seriesID: "show", seriesName: "Show", seasonID: season, season: number, number: number)),
        name: id.rawValue, userData: userData
    )
}

/// A show with two seasons: season 1 has e1 (watched) and e2 (half watched), season 2 has e3.
private let show: [MediaItem] = [
    MediaItem(id: "show", kind: .series, name: "Show", userData: UserData(unplayedCount: 2)),
    MediaItem(id: "s1", kind: .season, placement: .season(seriesID: "show", number: 1), name: "Season 1", userData: UserData(unplayedCount: 1)),
    MediaItem(id: "s2", kind: .season, placement: .season(seriesID: "show", number: 2), name: "Season 2", userData: UserData(unplayedCount: 1)),
    episode("e1", season: "s1", 1, UserData(played: true, lastPlayed: earlier)),
    episode("e2", season: "s1", 2, UserData(position: 300, lastPlayed: earlier)),
    episode("e3", season: "s2", 3),
]

private func rows(_ items: [MediaItem]) -> [ItemID: UserData] {
    Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.userData) })
}

@Test func markingASeasonWatchedMarksItsEpisodesAndRecountsTheShow() {
    let changed = rows(show.markingPlayed(true, "s1", at: now))
    #expect(Set(changed.keys) == ["show", "s1", "e1", "e2"], "season 2 is untouched")
    #expect(changed["e2"] == UserData(played: true, position: 0, lastPlayed: now))
    #expect(changed["s1"] == UserData(played: true, unplayedCount: 0))
    #expect(changed["show"] == UserData(played: false, unplayedCount: 1))
}

@Test func markingTheShowWatchedMarksEverything() {
    let changed = rows(show.markingPlayed(true, "show", at: now))
    #expect(Set(changed.keys) == ["show", "s1", "s2", "e1", "e2", "e3"])
    #expect(changed["e1"]?.lastPlayed == now, "an episode already watched is stamped again with the rest")
    #expect(changed["show"] == UserData(played: true, unplayedCount: 0))
    #expect(changed["s2"] == UserData(played: true, unplayedCount: 0))
    #expect(changed["e3"]?.lastPlayed == now)
}

@Test func markingTheShowUnwatchedClearsEveryEpisode() {
    let changed = rows(show.markingPlayed(false, "show", at: now))
    #expect(changed["e1"] == UserData(played: false, position: 0, lastPlayed: nil))
    #expect(changed["e2"] == UserData(played: false, position: 0, lastPlayed: nil))
    #expect(changed["e3"] == nil, "e3 was never watched")
    #expect(changed["s1"]?.unplayedCount == 2)
    #expect(changed["show"]?.unplayedCount == 3)
}

@Test func markingOneEpisodeRecountsItsSeasonAndShow() {
    let changed = rows(show.markingPlayed(true, "e3", at: now))
    #expect(Set(changed.keys) == ["show", "s2", "e3"])
    #expect(changed["s2"] == UserData(played: true, unplayedCount: 0))
    #expect(changed["show"]?.unplayedCount == 1)
}

@Test func aMovieOrAShowWithNoEpisodesCachedChangesAlone() {
    let movie = MediaItem(id: "m", kind: .movie, name: "Movie", userData: UserData(position: 90, lastPlayed: earlier))
    #expect([movie].markingPlayed(true, "m", at: now).map(\.userData) == [UserData(played: true, lastPlayed: now)])
    let series = MediaItem(id: "bare", kind: .series, name: "Bare")
    #expect([series].markingPlayed(true, "bare", at: now).first?.userData.played == true)
}

@Test func markingWhatIsAlreadySoChangesNothing() {
    #expect(show.markingPlayed(true, "e1", at: earlier).isEmpty)
}
