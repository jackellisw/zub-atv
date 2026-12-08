import Foundation
import JellyfinKit
import ZenCore

extension ServerKind {
    /// The product's name, as setup labels a server.
    var name: String {
        switch self {
        case .jellyfin: "Jellyfin"
        case .emby: "Emby"
        case .plex: "Plex"
        }
    }
}

/// How items read on screen: which artwork a card uses and how numbers are written.
extension MediaItem {
    /// 2:3 artwork. Episodes show their series' poster.
    var posterRef: ImageRef? {
        if kind == .episode, let series = images.parentTags[.primary] { return series }
        return images.ref(.primary, of: id)
    }

    /// 16:9 artwork. An episode's own still comes first; other items prefer a thumb, then a backdrop.
    var landscapeRef: ImageRef? {
        switch kind {
        case .episode: images.ref(.primary, of: id) ?? images.ref(.thumb, of: id) ?? images.ref(.backdrop, of: id)
        default: images.ref(.thumb, of: id) ?? images.ref(.backdrop, of: id) ?? images.ref(.primary, of: id)
        }
    }

    var backdropRef: ImageRef? { images.ref(.backdrop, of: id) ?? images.ref(.thumb, of: id) }
    var logoRef: ImageRef? { images.ref(.logo, of: id) }

    /// "S1 E2", or nil for anything that is not a numbered episode.
    var episodeLabel: String? {
        guard let episode, let number = episode.number else { return nil }
        return episode.season.map { "S\($0) E\(number)" } ?? "E\(number)"
    }

    /// Share of the runtime already watched, for progress bars.
    var progress: Double? {
        guard userData.isInProgress, let runtime, runtime > 0 else { return nil }
        return min(1, userData.position / runtime)
    }
}

enum Format {
    /// "1 h 52 min", "48 min".
    static func runtime(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        let (h, m) = (minutes / 60, minutes % 60)
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }

    /// "12:34", "1:02:03".
    static func timestamp(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// One sentence a person can act on, for errors from the network or the server.
    static func error(_ error: any Error) -> String {
        switch error {
        case MediaBrowserError.invalidAddress:
            "That doesn't look like a server address. Try something like 192.168.1.20:8096."
        case MediaBrowserError.wrongServer(let url):
            "Something answered at \(url.host() ?? url.absoluteString), but it isn't a Jellyfin or Emby server."
        case MediaBrowserError.unauthorized:
            "The server didn't accept your sign-in."
        case MediaBrowserError.quickConnectDisabled:
            "Quick Connect is turned off on this server. Sign in with your password instead."
        case MediaBrowserError.noDirectPlaySource:
            "The server didn't offer this file for direct play."
        case MediaBrowserError.http(let status):
            "The server answered with an error (HTTP \(status))."
        case let error as URLError:
            switch error.code {
            case .timedOut: "The server took too long to answer."
            case .cannotFindHost, .dnsLookupFailed: "Couldn't find that server. Check the address."
            case .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet:
                "Couldn't reach the server. Check that it's running and on the same network."
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate:
                "The server's secure connection failed. Try its http:// address."
            default: error.localizedDescription
            }
        default:
            error.localizedDescription
        }
    }
}
