import Foundation

/// Where a title's theme song can come from.
public enum ThemeSource: Hashable, Sendable {
    /// The server's own theme song for a show or movie: a `theme.mp3` in its folder, or one a
    /// server plugin such as Themerr saved there.
    case server(ItemID)
    /// Plex's public theme library, by a show's TVDB id. The endpoint is undocumented and holds
    /// no movies. It answers 404 for a show without a theme, and since December 2026 a Cloudflare
    /// 403 to every request from outside Plex's own apps.
    case plex(tvdbID: String)

    /// Where a show's or movie's theme is looked for, best first: the server's own song, which
    /// the server's owner chose, then Plex's by TVDB id.
    public static func lookup(title: ItemID, tvdbID: String?) -> [ThemeSource] {
        [.server(title)] + (tvdbID.map { [.plex(tvdbID: $0)] } ?? [])
    }

    /// Plex's file for the show. Nil for the server's song, or unless the TVDB id is digits only.
    public var plexURL: URL? {
        guard case .plex(let tvdbID) = self, !tvdbID.isEmpty, tvdbID.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return URL(string: "https://tvthemes.plexapp.com/\(tvdbID).mp3")
    }
}
