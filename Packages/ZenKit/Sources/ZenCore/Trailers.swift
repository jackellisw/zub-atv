import Foundation

/// Where a title's trailers are. A file on the server plays in the app's own player. A video on
/// a site such as YouTube can only open in that site's own Apple TV app, because tvOS has no web
/// view to embed a site's player in and the app does not pull streams out of web pages.
public struct Trailers: Hashable, Sendable {
    /// Trailer files the server keeps with the title (`Movie-trailer.mkv`, a `trailers` folder).
    public var local: Int
    /// Trailer pages elsewhere, best first: the server's remote trailers, or TMDB's videos.
    public var remote: [URL]

    public init(local: Int = 0, remote: [URL] = []) {
        self.local = local; self.remote = remote
    }

    /// The trailer to offer: the server's own file first, else the first web trailer whose app
    /// `canOpen` its link. Nil when nothing can play, so the page shows no Trailer button.
    public func playback(canOpen: (URL) -> Bool) -> TrailerPlayback? {
        if local > 0 { return .server }
        return remote.lazy.compactMap(TrailerApp.link).first(where: canOpen).map(TrailerPlayback.app)
    }
}

public enum TrailerPlayback: Hashable, Sendable {
    /// The server's first trailer file, in the app's player.
    case server
    /// A link that opens the trailer in another app.
    case app(URL)
}

/// The Apple TV apps a web trailer opens in, and the link each takes. These are the links
/// Jellyfin's own tvOS app (Swiftfin) opens trailers with, tested there on an Apple TV.
public enum TrailerApp {
    /// The URL schemes the app asks `canOpenURL` about; Info.plist lists them under
    /// `LSApplicationQueriesSchemes`, without which the answer is always no.
    public static let schemes = ["youtube", "vimeo"]

    /// The app link for a trailer page on YouTube or Vimeo; nil for any other site.
    public static func link(for page: URL) -> URL? {
        guard let host = page.host()?.lowercased() else { return nil }
        let path = page.pathComponents.filter { $0 != "/" }
        if host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com") {
            let query = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems
            let id = host == "youtu.be" ? path.first : query?.first { $0.name == "v" }?.value
            return id.flatMap { URL(string: "youtube://https://www.youtube.com/watch?v=\($0)") }
        }
        if host == "vimeo.com" || host.hasSuffix(".vimeo.com"), let id = path.last, id.allSatisfy(\.isNumber) {
            return URL(string: "vimeo://video/\(id)")
        }
        return nil
    }
}
