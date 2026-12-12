import CoreGraphics
import Foundation
import ImageIO
import ZenCore

/// Scrubbing previews cut from a trickplay manifest's tile sheets. The last few decoded
/// sheets stay in memory, and the neighbouring sheet loads ahead, so scrubbing across a
/// sheet boundary does not wait on the network.
public actor TrickplayThumbnails {
    public typealias Fetch = @Sendable (URL) async throws -> Data

    /// Dedicated session for trickplay sheets (no URLCache overhead, separate from API pool).
    public static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private let manifest: TrickplayManifest
    private let fetch: Fetch
    private let cachedSheets: Int
    private var sheets: [Int: Task<CGImage?, Never>] = [:]
    /// Sheet numbers, least recently used first.
    private var recent: [Int] = []

    /// A 10x10 sheet of 320 px thumbnails decodes to about 23 MB, so four sheets is the default.
    public init(manifest: TrickplayManifest, cachedSheets: Int = 4, fetch: @escaping Fetch = { try await TrickplayThumbnails.defaultSession.data(from: $0).0 }) {
        self.manifest = manifest
        self.cachedSheets = max(1, cachedSheets)
        self.fetch = fetch
    }

    /// The thumbnail for `time`, or nil when its sheet cannot be fetched or decoded.
    /// Copies the cropped tile into its own small backing store (~230 KB) so callers (such as
    /// `ChapterCard`) never pin the entire 23 MB sprite sheet in RAM.
    public func thumbnail(at time: TimeInterval, prefetchNeighbour: Bool = true) async -> CGImage? {
        let (sheet, column, row) = manifest.locate(time)
        // The neighbour first, so the sheet in use is the most recently used.
        if prefetchNeighbour, let neighbour = neighbour(of: time, in: sheet) { _ = load(neighbour) }
        let task = load(sheet)
        guard let image = await task.value else {
            if sheets[sheet] == task { forget(sheet) }
            return nil
        }
        let cell = CGRect(
            x: column * manifest.thumbnailWidth, y: row * manifest.thumbnailHeight,
            width: manifest.thumbnailWidth, height: manifest.thumbnailHeight
        ).intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !cell.isEmpty, let cropped = image.cropping(to: cell) else { return nil }
        return Self.detachTile(cropped)
    }

    /// Draws the cropped sub-image into a tiny standalone bitmap so the parent 23 MB sheet can be freed.
    private static func detachTile(_ tile: CGImage) -> CGImage {
        guard let ctx = CGContext(
            data: nil, width: tile.width, height: tile.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return tile }
        ctx.draw(tile, in: CGRect(x: 0, y: 0, width: tile.width, height: tile.height))
        return ctx.makeImage() ?? tile
    }

    /// The sheet a scrub is heading into: the next one from the back half of a sheet,
    /// the previous one from the front half.
    private func neighbour(of time: TimeInterval, in sheet: Int) -> Int? {
        let perSheet = manifest.columns * manifest.rows
        let index = max(0, min(manifest.count - 1, Int(time / manifest.interval)))
        let candidate = index % perSheet >= perSheet / 2 ? sheet + 1 : sheet - 1
        let sheetCount = (manifest.count + perSheet - 1) / perSheet
        return (0..<sheetCount).contains(candidate) ? candidate : nil
    }

    private func load(_ sheet: Int) -> Task<CGImage?, Never> {
        recent.removeAll { $0 == sheet }
        recent.append(sheet)
        if let task = sheets[sheet] { return task }
        let url = manifest.sheetURL(sheet)
        let fetch = fetch
        let task = Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let url, let data = try? await fetch(url) else { return nil }
            return Self.decode(data)
        }
        sheets[sheet] = task
        while recent.count > cachedSheets { forget(recent[0]) }
        return task
    }

    private func forget(_ sheet: Int) {
        sheets.removeValue(forKey: sheet)?.cancel()
        recent.removeAll { $0 == sheet }
    }

    /// Decodes now, not lazily on first draw, so cropping and drawing stay cheap.
    private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }
}
