import Foundation
import Testing
import ZenCore

private func episode(_ id: ItemID, season: Int, _ number: Int, _ userData: UserData = .init()) -> MediaItem {
    MediaItem(
        id: id, kind: .episode,
        placement: .episode(.init(seriesID: "s", seriesName: "Show", seasonID: nil, season: season, number: number)),
        name: id.rawValue, userData: userData
    )
}

private func watched(_ day: Double) -> UserData { UserData(played: true, lastPlayed: Date(timeIntervalSince1970: day * 86_400)) }
private func started(_ day: Double) -> UserData { UserData(position: 600, lastPlayed: Date(timeIntervalSince1970: day * 86_400)) }

@Test func freshShowStartsAtTheFirstEpisode() {
    let episodes = [episode("e1", season: 1, 1), episode("e2", season: 1, 2)]
    #expect(episodes.nextToPlay?.id == "e1")
    #expect([MediaItem]().nextToPlay == nil)
}

@Test func playsTheEpisodeAfterTheLastOneWatched() {
    let episodes = [
        episode("e1", season: 1, 1, watched(1)), episode("e2", season: 1, 2, watched(2)),
        episode("e3", season: 2, 1), episode("e4", season: 2, 2),
    ]
    #expect(episodes.nextToPlay?.id == "e3")
}

@Test func resumesAnUnfinishedEpisode() {
    let episodes = [episode("e1", season: 1, 1, watched(1)), episode("e2", season: 1, 2, started(2)), episode("e3", season: 1, 3)]
    #expect(episodes.nextToPlay?.id == "e2")
}

@Test func followsTheMostRecentlyWatchedNotTheFurthest() {
    // Rewatching from the start: e1 was watched after e3.
    let episodes = [episode("e1", season: 1, 1, watched(9)), episode("e2", season: 1, 2, watched(1)), episode("e3", season: 1, 3, watched(2))]
    #expect(episodes.nextToPlay?.id == "e2")
}

@Test func wrapsToTheFirstUnwatchedThenToTheStart() {
    let gap = [episode("e1", season: 1, 1), episode("e2", season: 1, 2, watched(1))]
    #expect(gap.nextToPlay?.id == "e1")
    let finished = [episode("e1", season: 1, 1, watched(1)), episode("e2", season: 1, 2, watched(2))]
    #expect(finished.nextToPlay?.id == "e1")
}

@Test func skipsSpecials() {
    let episodes = [episode("sp", season: 0, 1), episode("e1", season: 1, 1)]
    #expect(episodes.nextToPlay?.id == "e1")
    #expect([episode("sp", season: 0, 1)].nextToPlay?.id == "sp")
}
