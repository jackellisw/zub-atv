import Foundation

extension Array where Element == MediaItem {
    /// These rows (a movie, or a show's series, seasons and episodes) as they stand once the server
    /// marks `target` played or unplayed. The server marks every episode under a series or season,
    /// clears resume points, and counts each season and the series from its episodes, so this does
    /// the same. Only the rows that change come back, ready to write over the stored ones.
    public func markingPlayed(_ played: Bool, _ target: ItemID, at date: Date) -> [MediaItem] {
        func isUnderTarget(_ item: MediaItem) -> Bool {
            item.id == target || item.episode.map { $0.seasonID == target || $0.seriesID == target } ?? false
        }
        func mark(_ item: MediaItem) -> MediaItem {
            var item = item
            item.userData.played = played
            item.userData.position = 0
            item.userData.lastPlayed = played ? date : nil
            return item
        }
        let marked = map { ($0.kind == .episode || $0.kind == .movie) && isUnderTarget($0) ? mark($0) : $0 }
        let episodes = marked.filter { $0.kind == .episode }
        let changed = marked.map { item -> MediaItem in
            let children: [MediaItem] = switch item.kind {
            case .series: episodes.filter { $0.episode?.seriesID == item.id }
            case .season: episodes.filter { $0.episode?.seasonID == item.id }
            case .movie, .episode: []
            }
            guard !children.isEmpty else { return item.id == target ? mark(item) : item }
            var item = item
            let unplayed = children.count { !$0.userData.played }
            item.userData.unplayedCount = unplayed
            item.userData.played = unplayed == 0
            return item
        }
        return zip(self, changed).compactMap { $0 == $1 ? nil : $1 }
    }
}
