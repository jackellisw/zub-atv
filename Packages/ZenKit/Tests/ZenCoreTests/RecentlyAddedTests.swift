import Testing
import ZenCore

private func movie(_ id: ItemID) -> MediaItem { MediaItem(id: id, kind: .movie, name: id.rawValue) }

private func episode(_ id: ItemID, of series: ItemID) -> MediaItem {
    MediaItem(
        id: id, kind: .episode,
        placement: .episode(.init(seriesID: series, seriesName: series.rawValue, seasonID: nil, season: 1, number: 1)),
        name: id.rawValue
    )
}

@Test func showsWithSeveralNewEpisodesBecomeOneCardAtTheNewestEpisode() {
    let items = [
        episode("a3", of: "A"), movie("m1"), episode("a2", of: "A"), episode("b1", of: "B"),
        episode("a1", of: "A"), movie("m2"),
    ]
    let cards = RecentlyAdded.group(items, limit: 20)
    #expect(cards.map(\.id) == ["a3", "m1", "b1", "m2"])
    #expect(cards.map(\.newEpisodes) == [3, 1, 1, 1])
    #expect(cards[0].show?.seriesID == "A")
    // A lone new episode stays an episode card.
    #expect(cards[2].show == nil)
    #expect(cards[1].show == nil)
}

@Test func limitCountsCardsNotEpisodes() {
    let items = [episode("a2", of: "A"), episode("a1", of: "A"), movie("m1"), movie("m2"), episode("a0", of: "A")]
    let cards = RecentlyAdded.group(items, limit: 2)
    #expect(cards.map(\.id) == ["a2", "m1"])
    // Episodes past the cut still count toward a show already shown.
    #expect(cards[0].newEpisodes == 3)
    #expect(RecentlyAdded.group([], limit: 5).isEmpty)
}
