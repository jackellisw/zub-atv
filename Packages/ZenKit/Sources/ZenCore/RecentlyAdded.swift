import Foundation

/// One card in Recently Added: a movie, a lone new episode, or a show with
/// several new episodes, which stands where its newest episode would.
public struct RecentlyAdded: Hashable, Identifiable, Sendable {
    /// The movie or episode; for a show, its newest episode.
    public var item: MediaItem
    /// How many of the show's episodes arrived; 1 for a movie or a lone episode.
    public var newEpisodes: Int

    public var id: ItemID { item.id }
    /// The show this card stands for, when it groups several episodes.
    public var show: Placement.Episode? { newEpisodes > 1 ? item.episode : nil }

    /// Groups `items`, newest first, so each show appears once, at its newest
    /// episode, and keeps the first `limit` cards.
    public static func group(_ items: [MediaItem], limit: Int) -> [RecentlyAdded] {
        var cards: [RecentlyAdded] = []
        var showCard: [ItemID: Int] = [:]
        for item in items {
            guard let series = item.episode?.seriesID else {
                cards.append(RecentlyAdded(item: item, newEpisodes: 1))
                continue
            }
            if let index = showCard[series] {
                cards[index].newEpisodes += 1
            } else {
                showCard[series] = cards.count
                cards.append(RecentlyAdded(item: item, newEpisodes: 1))
            }
        }
        return Array(cards.prefix(limit))
    }
}
