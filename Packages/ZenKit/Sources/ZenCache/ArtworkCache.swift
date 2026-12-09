import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import ZenCore

public enum ArtworkError: Error {
    case badResponse(status: Int?)
    case undecodable
}

/// How soon a caller needs an image.
public enum ArtworkPriority: Sendable {
    /// On screen now.
    case visible
    /// About to scroll on screen.
    case prefetch
}

/// Posters and backdrops, decoded to the size and shape a cell draws them at.
/// Memory first, then `<Caches>/ZenMedia/<storageKey>/artwork/`, then the server.
///
/// A load lives only while someone waits for it: when the last caller's task is
/// cancelled (its cell scrolled away, its prefetch was called off), the load and its
/// server request are cancelled too. Server requests run as many at a time as the
/// session opens connections to a host; the rest queue here, so that what is on screen
/// goes first: the newest visible request, then prefetches oldest first.
public actor ArtworkCache {
    private struct Key: Hashable {
        var ref: ImageRef
        var width: Int
        var cornerRadius: Int
        var name: String {
            let image = "\(ref.item.rawValue)/\(ref.kind.rawValue)/\(ref.tag)/\(width)"
            return cornerRadius > 0 ? "\(image)/r\(cornerRadius)" : image
        }
    }

    private final class Entry: Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private struct Waiter {
        var continuation: CheckedContinuation<CGImage, Error>
        var priority: ArtworkPriority
    }

    /// One image on its way, and everyone waiting for it.
    private final class Load {
        let key: Key
        /// Tells this load from a later one for the same key, when its tasks report back.
        let id: Int
        var waiters: [Int: Waiter] = [:]
        /// Reading the disk, then, after its turn in the queue, fetching from the server.
        var task: Task<Void, Never>?
        var isVisible: Bool { waiters.values.contains { $0.priority == .visible } }

        init(_ key: Key, id: Int) {
            self.key = key
            self.id = id
        }
    }

    private let directory: URL
    private let server: any MediaServer
    private let session: URLSession
    /// NSCache is thread-safe; reading it without hopping onto the actor lets a cell draw a hit in the same frame.
    private nonisolated(unsafe) let memory = NSCache<NSString, Entry>()
    private var loading: [Key: Load] = [:]
    /// Loads the disk did not have, waiting for a server request, in the order they joined.
    private var queue: [Load] = []
    private var fetching = 0
    /// Server requests at once; more would queue inside URLSession, first come first served.
    private let connections: Int
    /// Numbers each waiter and load.
    private var lastID = 0

    public init(directory: CacheDirectory, server: any MediaServer, session: URLSession = .shared, memoryLimit: Int = 256 << 20) {
        self.directory = directory.artwork
        self.server = server
        self.session = session
        connections = max(1, session.configuration.httpMaximumConnectionsPerHost)
        memory.totalCostLimit = memoryLimit
        try? FileManager.default.createDirectory(at: directory.artwork, withIntermediateDirectories: true)
    }

    /// The image if it is already decoded in memory. Never waits.
    public nonisolated func cachedImage(_ ref: ImageRef, width: Int, cornerRadius: Int = 0) -> CGImage? {
        memory.object(forKey: Key(ref: ref, width: width, cornerRadius: cornerRadius).name as NSString)?.image
    }

    /// The image `width` pixels wide, with its corners cut to `cornerRadius` pixels when that
    /// is above zero. tvOS's focus effect lifts the whole view, so rounded posters need
    /// rounded pixels rather than a clipping view. Concurrent calls for the same image share
    /// one load. Cancelling the calling task throws `CancellationError` at once.
    public func image(_ ref: ImageRef, width: Int, cornerRadius: Int = 0, priority: ArtworkPriority = .visible) async throws -> CGImage {
        let key = Key(ref: ref, width: width, cornerRadius: cornerRadius)
        if let hit = memory.object(forKey: key.name as NSString) { return hit.image }
        try Task.checkCancellation()
        lastID += 1
        let id = lastID
        // `join` runs before this task can suspend, so `leave` always finds the waiter.
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                join(key, id: id, Waiter(continuation: continuation, priority: priority))
            }
        } onCancel: {
            Task { await self.leave(key, id: id) }
        }
    }

    private func join(_ key: Key, id: Int, _ waiter: Waiter) {
        if let load = loading[key] {
            load.waiters[id] = waiter
            // Now wanted on screen: it counts as the newest visible request.
            if waiter.priority == .visible, let index = queue.firstIndex(where: { $0 === load }) {
                queue.append(queue.remove(at: index))
            }
            return
        }
        lastID += 1
        let load = Load(key, id: lastID)
        load.waiters[id] = waiter
        loading[key] = load
        let file = file(for: key)
        let token = load.id
        load.task = Task.detached(priority: .userInitiated) {
            let image = Self.read(file, width: key.width, cornerRadius: key.cornerRadius)
            await self.read(key, token, image)
        }
    }

    /// The load for `key` if it is still the one `token` names, not cancelled or replaced.
    private func current(_ key: Key, _ token: Int) -> Load? {
        loading[key].flatMap { $0.id == token ? $0 : nil }
    }

    private func read(_ key: Key, _ token: Int, _ image: CGImage?) {
        guard let load = current(key, token) else { return }
        if let image { return finish(load, .success(image)) }
        queue.append(load)
        startFetches()
    }

    private func startFetches() {
        while fetching < connections, !queue.isEmpty {
            let load = queue.remove(at: queue.lastIndex { $0.isVisible } ?? 0)
            let key = load.key
            let url = server.imageURL(key.ref, maxWidth: key.width)
            let file = file(for: key)
            let session = session
            let token = load.id
            fetching += 1
            load.task = Task.detached(priority: .userInitiated) {
                let result: Result<CGImage, Error>
                do {
                    result = .success(try await Self.fetch(url, file: file, width: key.width, cornerRadius: key.cornerRadius, session: session))
                } catch {
                    result = .failure(error)
                }
                await self.fetched(key, token, result)
            }
        }
    }

    private func fetched(_ key: Key, _ token: Int, _ result: Result<CGImage, Error>) {
        fetching -= 1
        if let load = current(key, token) { finish(load, result) }
        startFetches()
    }

    private func finish(_ load: Load, _ result: Result<CGImage, Error>) {
        loading[load.key] = nil
        if case .success(let image) = result {
            memory.setObject(Entry(image), forKey: load.key.name as NSString, cost: image.bytesPerRow * image.height)
        }
        for waiter in load.waiters.values { waiter.continuation.resume(with: result) }
    }

    /// A waiter's task was cancelled. The last one to leave cancels the load and its request.
    private func leave(_ key: Key, id: Int) {
        guard let load = loading[key], let waiter = load.waiters.removeValue(forKey: id) else { return }
        waiter.continuation.resume(throwing: CancellationError())
        guard load.waiters.isEmpty else { return }
        loading[key] = nil
        queue.removeAll { $0 === load }
        load.task?.cancel()
    }

    /// The server's bytes for the key's width, shared by every corner radius. Named after the
    /// request without its host, so a change in what the app asks for (a quality, say) fetches
    /// anew, and a new address for the same server does not.
    private func file(for key: Key) -> URL {
        let url = server.imageURL(key.ref, maxWidth: key.width)
        let request = url.path() + "?" + (url.query() ?? "")
        return directory.appending(path: SHA256.hash(data: Data(request.utf8)).map { String(format: "%02x", $0) }.joined())
    }

    private static func read(_ file: URL, width: Int, cornerRadius: Int) -> CGImage? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        if let image = decode(data, width: width, cornerRadius: cornerRadius) { return image }
        try? FileManager.default.removeItem(at: file)
        return nil
    }

    private static func fetch(_ url: URL, file: URL, width: Int, cornerRadius: Int, session: URLSession) async throws -> CGImage {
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
