import Foundation
import ZenCore

/// Theme songs on disk under `<Caches>/ZenMedia/<storageKey>/themes/`, one file per source.
/// A miss downloads the whole file; concurrent asks for one source share the download. A source
/// with no song (the server lists none, or a 4xx answer) is remembered until the app quits, so
/// it is asked for once.
public actor ThemeSongCache {
    /// Dedicated session without URLCache so audio files aren't cached twice and don't contend
    /// with interactive Jellyfin/Emby API requests.
    public static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 2
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    private static let maxDiskBytes: Int64 = 100 << 20

    private final class Load {
        var waiters: [Int: CheckedContinuation<URL?, Never>] = [:]
        var task: Task<Void, Never>?
    }

    private let directory: URL
    private let server: any MediaServer
    private let session: URLSession
    private var missing: Set<ThemeSource> = []
    private var loading: [ThemeSource: Load] = [:]
    private var lastID = 0
    private var directoryReady = false
    private var downloadsSinceTrim = 0

    public init(directory: CacheDirectory, server: any MediaServer, session: URLSession = ThemeSongCache.defaultSession) {
        self.directory = directory.themes
        self.server = server
        self.session = session
    }

    private func ensureDirectory() {
        guard !directoryReady else { return }
        directoryReady = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// The local file of the first of `sources` that has a song, or nil when none has one or
    /// the downloads failed.
    public func file(for sources: [ThemeSource]) async -> URL? {
        for source in sources {
            if Task.isCancelled { return nil }
            if let file = await file(source) { return file }
        }
        return nil
    }

    private func file(_ source: ThemeSource) async -> URL? {
        guard !Task.isCancelled, !missing.contains(source), let file = path(source) else { return nil }
        ensureDirectory()
        if FileManager.default.fileExists(atPath: file.path()) {
            // Touch mtime lazily for LRU eviction.
            let path = file
            Task.detached(priority: .background) {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path.path())
            }
            return file
        }
        lastID += 1
        let id = lastID
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                join(source, file: file, id: id, continuation: continuation)
            }
        } onCancel: {
            Task { await self.leave(source, id: id) }
        }
    }

    private func join(_ source: ThemeSource, file: URL, id: Int, continuation: CheckedContinuation<URL?, Never>) {
        if let load = loading[source] {
            load.waiters[id] = continuation
            return
        }
        let load = Load()
        load.waiters[id] = continuation
        loading[source] = load
        let server = server
        let session = session
        load.task = Task.detached(priority: .utility) {
            let outcome = await Self.download(source, to: file, server: server, session: session)
            await self.finish(source, outcome: outcome)
        }
    }

    private func leave(_ source: ThemeSource, id: Int) {
        guard let load = loading[source], let waiter = load.waiters.removeValue(forKey: id) else { return }
        waiter.resume(returning: nil)
        guard load.waiters.isEmpty else { return }
        loading[source] = nil
        load.task?.cancel()
    }

    private enum DownloadOutcome: Sendable {
        case file(URL)
        case missing
        case transientFailure
    }

    private func finish(_ source: ThemeSource, outcome: DownloadOutcome) {
        guard let load = loading.removeValue(forKey: source) else { return }
        let result: URL?
        switch outcome {
        case .file(let url):
            result = url
            downloadsSinceTrim += 1
            if downloadsSinceTrim >= 8 {
                downloadsSinceTrim = 0
                let dir = directory
                Task.detached(priority: .background) { Self.trimDiskCache(in: dir) }
            }
        case .missing:
            missing.insert(source)
            result = nil
        case .transientFailure:
            result = nil
        }
        for waiter in load.waiters.values { waiter.resume(returning: result) }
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

    private static func download(_ source: ThemeSource, to file: URL, server: any MediaServer, session: URLSession) async -> DownloadOutcome {
        let url: URL?
        switch source {
        case .server(let id):
            do { url = try await server.themeSong(of: id) } catch { return .transientFailure }
        case .plex:
            url = source.plexURL
        }
        guard !Task.isCancelled else { return .transientFailure }
        guard let url else { return .missing }
        guard let (tempURL, response) = try? await session.download(from: url),
              let status = (response as? HTTPURLResponse)?.statusCode
        else { return .transientFailure }
        defer { try? FileManager.default.removeItem(at: tempURL) }
        guard !Task.isCancelled else { return .transientFailure }
        if (400..<500).contains(status) { return .missing }
        guard (200..<300).contains(status) else { return .transientFailure }
        do {
            if FileManager.default.fileExists(atPath: file.path()) {
                _ = try FileManager.default.replaceItemAt(file, withItemAt: tempURL)
            } else {
                try FileManager.default.moveItem(at: tempURL, to: file)
            }
            return .file(file)
        } catch {
            return .transientFailure
        }
    }

    private static func trimDiskCache(in directory: URL) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: .skipsHiddenFiles) else { return }
        var entries: [(url: URL, size: Int64, date: Date)] = []
        var total: Int64 = 0
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), let size = values.fileSize else { continue }
            let bytes = Int64(size)
            total += bytes
            entries.append((url, bytes, values.contentModificationDate ?? .distantPast))
        }
        guard total > maxDiskBytes else { return }
        entries.sort { $0.date < $1.date }
        let target = maxDiskBytes * 3 / 4
        for entry in entries where total > target {
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}
