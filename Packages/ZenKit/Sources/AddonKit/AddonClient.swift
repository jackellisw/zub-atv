import Foundation

/// Talks the Stremio addon protocol: installs addons from a pasted link and asks
/// installed addons for streams. Holds no state; the app owns the installed list.
public struct AddonClient: Sendable {
    /// Dedicated session for Stremio addons so slow external debrid addons never contend with
    /// local Jellyfin/Emby/Seerr requests on `URLSession.shared`.
    public static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 8
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    public var session: URLSession
    /// Per addon. Debrid addons can take several seconds; past this, that addon is skipped.
    public var timeout: Duration

    public init(session: URLSession = AddonClient.defaultSession, timeout: Duration = .seconds(15)) {
        self.session = session; self.timeout = timeout
    }

    /// Fetches and validates the manifest behind a pasted link.
    public func install(link: String) async throws -> InstalledAddon {
        guard let url = InstalledAddon.manifestURL(fromLink: link) else { throw AddonError.invalidLink }
        let data: Data
        do {
            data = try await get(url)
        } catch let error as AddonError {
            throw error
        } catch {
            throw AddonError.unreachable
        }
        guard let manifest = try? JSONDecoder().decode(AddonManifest.self, from: data) else { throw AddonError.notAnAddon }
        if manifest.configurationRequired { throw AddonError.needsConfiguration(addonName: manifest.name) }
        guard manifest.offersMovieOrSeriesStreams else { throw AddonError.noStreams(addonName: manifest.name) }
        return InstalledAddon(manifestURL: url, manifest: manifest)
    }

    /// Asks every addon that serves `content` at once. Results come back in install order,
    /// then each addon's own order (best first). An addon that fails or runs past
    /// `timeout` contributes nothing; once fast addons have returned playable streams, remaining
    /// hanging addons get a short grace window rather than blocking playback for the full 15 s.
    public func streams(for content: ContentID, from addons: [InstalledAddon]) async -> [AddonStream] {
        let asked = addons.filter { $0.manifest.servesStreams(for: content) }
        guard !asked.isEmpty else { return [] }
        if asked.count == 1 {
            return await streams(for: content, from: asked[0])
        }
        let grace = min(timeout, Duration.seconds(2.5))
        return await withTaskGroup(of: (Int?, [AddonStream]).self) { group in
            for (index, addon) in asked.enumerated() {
                group.addTask { (index, await self.streams(for: content, from: addon)) }
            }
            var results = Array(repeating: [AddonStream](), count: asked.count)
            var answered = 0
            var graceStarted = false
            for await (index, streams) in group {
                guard let index else {
                    // Grace timer fired after we already have playable streams: stop waiting on slow addons.
                    group.cancelAll()
                    break
                }
                results[index] = streams
                answered += 1
                if answered == asked.count {
                    group.cancelAll()
                    break
                }
                if !streams.isEmpty && !graceStarted {
                    graceStarted = true
                    group.addTask {
                        try? await Task.sleep(for: grace)
                        return (nil, [])
                    }
                }
            }
            return results.flatMap { $0 }
        }
    }

    private func streams(for content: ContentID, from addon: InstalledAddon) async -> [AddonStream] {
        await withTaskGroup(of: [AddonStream]?.self) { group in
            group.addTask {
                guard let data = try? await get(addon.streamURL(for: content)),
                      let response = try? JSONDecoder().decode(StreamResponse.self, from: data) else { return [] }
                return response.playable(from: addon)
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? []
        }
    }

    private func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout / .seconds(1)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw AddonError.http(status: status) }
        return data
    }
}
