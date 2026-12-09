import Foundation
import ZenCore

/// Theme songs on disk under `<Caches>/ZenMedia/<storageKey>/themes/`, one `<tvdbID>.mp3` each.
/// A miss downloads the whole file; concurrent asks for one show share the download. A show
/// Plex has no theme for (404) is remembered until the app quits, so it is asked for once.
public actor ThemeSongCache {
    private let directory: URL
    private let session: URLSession
    private var missing: Set<String> = []
    private var loading: [String: Task<URL?, Never>] = [:]

    public init(directory: CacheDirectory, session: URLSession = .shared) {
        self.directory = directory.themes
        self.session = session
        try? FileManager.default.createDirectory(at: directory.themes, withIntermediateDirectories: true)
    }

    /// The local file of the show's theme, or nil when it has none or the download failed.
    public func file(tvdbID: String) async -> URL? {
        guard let url = ThemeSong.url(tvdbID: tvdbID), !missing.contains(tvdbID) else { return nil }
        let file = directory.appending(path: "\(tvdbID).mp3")
        if FileManager.default.fileExists(atPath: file.path()) { return file }
        if let load = loading[tvdbID] { return await load.value }
        let task = Task {
            defer { loading[tvdbID] = nil }
            guard let (data, response) = try? await session.data(from: url),
                  let status = (response as? HTTPURLResponse)?.statusCode
            else { return nil as URL? }
            if status == 404 { missing.insert(tvdbID) }
            guard (200..<300).contains(status), (try? data.write(to: file, options: .atomic)) != nil else { return nil }
            return file
        }
        loading[tvdbID] = task
        return await task.value
    }
}
