#if os(tvOS)
import AVFoundation
import os
import UniformTypeIdentifiers

/// Hands AVPlayer a remux's master playlist cut down by `CopyOnlyMaster`, so it never sees a
/// variant the server would re-encode. Only the master goes through here: the playlist it
/// returns names everything else by absolute HTTP URLs.
final class MasterPlaylistLoader: NSObject, AVAssetResourceLoaderDelegate, Sendable {
    enum Mode: Sendable {
        case master
        /// Redirects to the first copy variant's media playlist, which skips AVPlayer's variant
        /// choice: its display-range check, and the simulator's refusal of HEVC behind a master
        /// (CoreMedia -12927). The engine flag that skips the rule's checks uses it.
        case mediaPlaylist
    }

    let queue = DispatchQueue(label: "ZenPlayer.master-playlist")
    private let headers: [String: String]
    private let mode: Mode

    init(headers: [String: String], mode: Mode) {
        self.headers = headers
        self.mode = mode
    }

    private static let schemes = ["http": "zen-master", "https": "zen-masters"]

    /// The URL to give AVPlayer for `master`, which brings its request to this loader.
    static func asset(for master: URL) -> URL {
        guard var components = URLComponents(url: master, resolvingAgainstBaseURL: false), let scheme = components.scheme else { return master }
        components.scheme = schemes[scheme]
        return components.url ?? master
    }

    private static func original(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false), let scheme = components.scheme,
              let http = schemes.first(where: { $0.value == scheme })?.key
        else { return nil }
        components.scheme = http
        return components.url
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = loadingRequest.request.url, let master = Self.original(url) else { return false }
        var request = URLRequest(url: master)
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let pending = Pending(request: loadingRequest)
        Self.session.dataTask(with: request) { [queue, mode] data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) }
            queue.async {
                guard status == 200, let text else {
                    log.error("master playlist HTTP \(status, privacy: .public): \(error?.localizedDescription ?? "-", privacy: .public)")
                    return pending.request.finishLoading(with: error ?? URLError(.badServerResponse))
                }
                let trimmed = CopyOnlyMaster.trim(text, base: master)
                if mode == .mediaPlaylist {
                    guard let variant = CopyOnlyMaster.firstVariant(trimmed) else {
                        return pending.request.finishLoading(with: URLError(.resourceUnavailable))
                    }
                    pending.request.redirect = URLRequest(url: variant)
                    pending.request.response = HTTPURLResponse(url: variant, statusCode: 302, httpVersion: nil, headerFields: nil)
                    return pending.request.finishLoading()
                }
                let data = Data(trimmed.utf8)
                if let info = pending.request.contentInformationRequest {
                    info.contentType = UTType.m3uPlaylist.identifier
                    info.contentLength = Int64(data.count)
                    info.isByteRangeAccessSupported = false
                }
                pending.request.dataRequest?.respond(with: data)
                pending.request.finishLoading()
            }
        }.resume()
        return true
    }
}

/// The loading request is used only on the loader's queue.
private struct Pending: @unchecked Sendable {
    let request: AVAssetResourceLoadingRequest
}

private let log = Logger(subsystem: "ZenPlayer", category: "native")
#endif
