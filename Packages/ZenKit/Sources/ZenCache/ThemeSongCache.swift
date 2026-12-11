import Foundation
import ZenCore

/// Theme songs on disk under `<Caches>/ZenMedia/<storageKey>/themes/`, one file per source.
/// A miss downloads the whole file; concurrent asks for one source share the download. A source
/// with no song (the server lists none, or a 4xx answer) is remembered until the app quits, so
/// it is asked for once.
public actor ThemeSongCache {
    private let directory: URL
    private let server: any MediaServer
    private let session: URLSession
    private var missing: Set<ThemeSource> = []
    private var loading: [ThemeSource: Task<URL?, Never>] = [:]

    public init(directory: CacheDirectory, server: any MediaServer, session: URLSession = .shared) {
        self.directory = directory.themes
        self.server = server
        self.session = session
        try? FileManager.default.createDirectory(at: directory.themes, withIntermediateDirectories: true)
    }

    /// The local file of the first of `sources` that has a song, or nil when none has one or
    /// the downloads failed.
    public func file(for sources: [ThemeSource]) async -> URL? {
        for source in sources {
            if let file = await file(source) { return file }
        }
        return nil
    }

    private func file(_ source: ThemeSource) async -> URL? {
        guard !missing.contains(source), let file = path(source) else { return nil }
        if FileManager.default.fileExists(atPath: file.path()) { return file }
        if let load = loading[source] { return await load.value }
        let task = Task {
            defer { loading[source] = nil }
            return await download(source, to: file)
        }
        loading[source] = task
        return await task.value
    }

    /// A server's song keeps no extension, because it may be in any format and the player reads
    /// the format from the bytes. Plex's keeps `<tvdbID>.mp3`, so songs cached before Plex
    /// stopped answering still play.
    private func path(_ source: ThemeSource) -> URL? {
        switch source {
        case .server(let id): directory.appending(path: "server-\(id.rawValue)")
        case .plex(let tvdbID): source.plexURL.map { _ in directory.appending(path: "\(tvdbID).mp3") }
        }
    }

    private func download(_ source: ThemeSource, to file: URL) async -> URL? {
        let url: URL?
        switch source {
        case .server(let id):
            do { url = try await server.themeSong(of: id) } catch { return nil }
        case .plex:
            url = source.plexURL
        }
        guard let url else {
            missing.insert(source)
            return nil
        }
        guard let (data, response) = try? await session.data(from: url),
              let status = (response as? HTTPURLResponse)?.statusCode
        else { return nil }
        if (400..<500).contains(status) { missing.insert(source) }
        guard (200..<300).contains(status), (try? data.write(to: file, options: .atomic)) != nil else { return nil }
        return file
    }
}
