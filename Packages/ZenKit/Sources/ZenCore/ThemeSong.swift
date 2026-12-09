import Foundation

/// A TV show's theme song from Plex's public theme library, keyed by the show's TVDB id.
/// The endpoint is undocumented; it answers 404 for a show without a theme. Movies have none.
public enum ThemeSong {
    /// Nil unless `tvdbID` is a TVDB id: digits only.
    public static func url(tvdbID: String) -> URL? {
        guard !tvdbID.isEmpty, tvdbID.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return URL(string: "https://tvthemes.plexapp.com/\(tvdbID).mp3")
    }
}
