import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import ZenCore

public enum ArtworkError: Error {
    case badResponse(status: Int?)
    case undecodable
}

/// Posters and backdrops, decoded to the size a cell draws them at.
/// Memory first, then `<Caches>/ZenMedia/<storageKey>/artwork/`, then the server.
public actor ArtworkCache {
    private struct Key: Hashable {
        var ref: ImageRef
        var width: Int
        var name: String { "\(ref.item.rawValue)/\(ref.kind.rawValue)/\(ref.tag)/\(width)" }
    }

    private final class Entry: Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private let directory: URL
    private let server: any MediaServer
    private let session: URLSession
    /// NSCache is thread-safe; reading it without hopping onto the actor lets a cell draw a hit in the same frame.
    private nonisolated(unsafe) let memory = NSCache<NSString, Entry>()
    private var loading: [Key: Task<CGImage, Error>] = [:]

    public init(directory: CacheDirectory, server: any MediaServer, session: URLSession = .shared, memoryLimit: Int = 256 << 20) {
        self.directory = directory.artwork
        self.server = server
        self.session = session
        memory.totalCostLimit = memoryLimit
        try? FileManager.default.createDirectory(at: directory.artwork, withIntermediateDirectories: true)
    }

    /// The image if it is already decoded in memory. Never waits.
    public nonisolated func cachedImage(_ ref: ImageRef, width: Int) -> CGImage? {
        memory.object(forKey: Key(ref: ref, width: width).name as NSString)?.image
    }

    /// The image `width` pixels wide. Concurrent calls for the same image share one load.
    public func image(_ ref: ImageRef, width: Int) async throws -> CGImage {
        let key = Key(ref: ref, width: width)
        if let hit = memory.object(forKey: key.name as NSString) { return hit.image }
        if let pending = loading[key] { return try await pending.value }

        let file = directory.appending(path: SHA256.hash(data: Data(key.name.utf8)).map { String(format: "%02x", $0) }.joined())
        let url = server.imageURL(ref, maxWidth: width)
        let session = session
        let load = Task.detached(priority: .userInitiated) {
            try await Self.load(url: url, file: file, width: width, session: session)
        }
        loading[key] = load
        defer { loading[key] = nil }
        let image = try await load.value
        memory.setObject(Entry(image), forKey: key.name as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    /// Starts loading images a grid is about to show. Failures are left for the visible load to report.
    public nonisolated func prefetch(_ refs: [ImageRef], width: Int) {
        for ref in refs where cachedImage(ref, width: width) == nil {
            Task { _ = try? await image(ref, width: width) }
        }
    }

    private static func load(url: URL, file: URL, width: Int, session: URLSession) async throws -> CGImage {
        if let data = try? Data(contentsOf: file) {
            if let image = downsample(data, width: width) { return image }
            try? FileManager.default.removeItem(at: file)
        }
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode
        guard let status, (200..<300).contains(status) else { throw ArtworkError.badResponse(status: status) }
        guard let image = downsample(data, width: width) else { throw ArtworkError.undecodable }
        try? data.write(to: file, options: .atomic)
        return image
    }

    /// Decodes straight to `width` pixels wide, so a full-size image never sits in memory.
    private static func downsample(_ data: Data, width: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let sourceWidth = properties[kCGImagePropertyPixelWidth] as? Int,
              let sourceHeight = properties[kCGImagePropertyPixelHeight] as? Int,
              sourceWidth > 0
        else { return nil }
        let longSide = max(width, Int((Double(width) * Double(sourceHeight) / Double(sourceWidth)).rounded()))
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longSide,
        ] as CFDictionary)
    }
}
