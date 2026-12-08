import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import ZenCore

public enum ArtworkError: Error {
    case badResponse(status: Int?)
    case undecodable
}

/// Posters and backdrops, decoded to the size and shape a cell draws them at.
/// Memory first, then `<Caches>/ZenMedia/<storageKey>/artwork/`, then the server.
public actor ArtworkCache {
    private struct Key: Hashable {
        var ref: ImageRef
        var width: Int
        var cornerRadius: Int
        /// The server's bytes for this width, shared by every corner radius.
        var fileName: String { "\(ref.item.rawValue)/\(ref.kind.rawValue)/\(ref.tag)/\(width)" }
        var name: String { cornerRadius > 0 ? "\(fileName)/r\(cornerRadius)" : fileName }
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
    public nonisolated func cachedImage(_ ref: ImageRef, width: Int, cornerRadius: Int = 0) -> CGImage? {
        memory.object(forKey: Key(ref: ref, width: width, cornerRadius: cornerRadius).name as NSString)?.image
    }

    /// The image `width` pixels wide, with its corners cut to `cornerRadius` pixels when that
    /// is above zero. tvOS's focus effect lifts the whole view, so rounded posters need
    /// rounded pixels rather than a clipping view. Concurrent calls for the same image share one load.
    public func image(_ ref: ImageRef, width: Int, cornerRadius: Int = 0) async throws -> CGImage {
        let key = Key(ref: ref, width: width, cornerRadius: cornerRadius)
        if let hit = memory.object(forKey: key.name as NSString) { return hit.image }
        if let pending = loading[key] { return try await pending.value }

        let file = directory.appending(path: SHA256.hash(data: Data(key.fileName.utf8)).map { String(format: "%02x", $0) }.joined())
        let url = server.imageURL(ref, maxWidth: width)
        let session = session
        let load = Task.detached(priority: .userInitiated) {
            try await Self.load(url: url, file: file, width: width, cornerRadius: cornerRadius, session: session)
        }
        loading[key] = load
        defer { loading[key] = nil }
        let image = try await load.value
        memory.setObject(Entry(image), forKey: key.name as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    /// Starts loading images a grid is about to show. Failures are left for the visible load to report.
    public nonisolated func prefetch(_ refs: [ImageRef], width: Int, cornerRadius: Int = 0) {
        for ref in refs where cachedImage(ref, width: width, cornerRadius: cornerRadius) == nil {
            Task { _ = try? await image(ref, width: width, cornerRadius: cornerRadius) }
        }
    }

    private static func load(url: URL, file: URL, width: Int, cornerRadius: Int, session: URLSession) async throws -> CGImage {
        if let data = try? Data(contentsOf: file) {
            if let image = decode(data, width: width, cornerRadius: cornerRadius) { return image }
            try? FileManager.default.removeItem(at: file)
        }
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode
        guard let status, (200..<300).contains(status) else { throw ArtworkError.badResponse(status: status) }
        guard let image = decode(data, width: width, cornerRadius: cornerRadius) else { throw ArtworkError.undecodable }
        try? data.write(to: file, options: .atomic)
        return image
    }

    private static func decode(_ data: Data, width: Int, cornerRadius: Int) -> CGImage? {
        guard let image = downsample(data, width: width) else { return nil }
        return cornerRadius > 0 ? rounded(image, radius: cornerRadius) : image
    }

    /// Redraws `image` with transparent rounded corners.
    private static func rounded(_ image: CGImage, radius: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
              )
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: CGFloat(radius), cornerHeight: CGFloat(radius), transform: nil))
        context.clip()
        context.draw(image, in: rect)
        return context.makeImage()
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
