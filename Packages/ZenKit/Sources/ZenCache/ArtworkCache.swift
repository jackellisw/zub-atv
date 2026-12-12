import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import Synchronization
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
/// server request are cancelled too. Both disk decodes and server requests are bounded
/// and priority-ordered so what is on screen always goes first: the newest visible
/// request, then prefetches oldest first.
public actor ArtworkCache {
    private struct Key: Hashable, Sendable {
        var ref: ImageRef
        var width: Int
        var cornerRadius: Int
    }

    /// Allocation-lean `NSCache` key avoiding String interpolation on every cell dequeue.
    private final class CacheKey: NSObject {
        let key: Key
        private let cachedHash: Int

        init(_ key: Key) {
            self.key = key
            self.cachedHash = key.hashValue
        }

        override var hash: Int { cachedHash }

        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? CacheKey else { return false }
            return key == other.key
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
        let url: URL
        let file: URL
        var waiters: [Int: Waiter] = [:]
        /// Reading the disk, then, after its turn in the queue, fetching from the server.
        var task: Task<Void, Never>?
        var isVisible: Bool { waiters.values.contains { $0.priority == .visible } }

        init(_ key: Key, id: Int, url: URL, file: URL) {
            self.key = key
            self.id = id
            self.url = url
            self.file = file
        }
    }

    /// Dedicated session for artwork: disables URLCache (eliminating double disk caching),
    /// keeps a separate connection pool from API calls, and allows 8 concurrent connections.
    public static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 8
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    /// Bytes currently being flushed to disk in the background, shared across cache instances
    /// so UI returns immediately after decode while concurrent or relaunched reads never miss.
    private static let pendingWrites = Mutex<[URL: (token: UInt64, data: Data)]>([:])
    private static let writeSequence = Mutex<UInt64>(0)
    /// Serializes disk writes so fast scrolling doesn't launch dozens of concurrent atomic APFS writes.
    private static let writeQueue = DispatchQueue(label: "ZenCache.artwork.write", qos: .utility)
    private static let maxDiskBytes: Int64 = 512 << 20
    private static let negativeCacheTTL: Duration = .seconds(30)
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let hexDigits = Array("0123456789abcdef".utf8)
    /// Caps concurrent CPU/disk decodes so fast grid scrolls never starve the main thread.
    private static let maxDiskDecodes = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 1))

    private enum DecodeWork {
        case disk
        case bytes(Data)
        case round(CGImage)
    }

    private let directory: URL
    private let server: any MediaServer
    private let session: URLSession
    /// NSCache is thread-safe; reading it without hopping onto the actor lets a cell draw a hit in the same frame.
    private nonisolated(unsafe) let memory = NSCache<CacheKey, Entry>()
    private var loading: [Key: Load] = [:]
    /// Loads waiting for a CPU/disk decode slot (covers disk reads, network byte decodes, and rounding).
    private var diskQueue: [(load: Load, work: DecodeWork)] = []
    private var decodingDisk = 0
    /// Loads the disk did not have, waiting for a server request, in the order they joined.
    private var queue: [Load] = []
    private var fetching = 0
    /// Short-lived negative cache for 404/undecodable URLs so scrolling doesn't hammer the server.
    private var failures: [URL: (error: ArtworkError, expires: ContinuousClock.Instant)] = [:]
    /// Server requests at once; more would queue inside URLSession, first come first served.
    private let connections: Int
    /// Numbers each waiter and load.
    private var lastID = 0
    private var directoryReady = false
    private var writesSinceTrim = 0

    public init(directory: CacheDirectory, server: any MediaServer, session: URLSession = ArtworkCache.defaultSession, memoryLimit: Int = 160 << 20) {
        self.directory = directory.artwork
        self.server = server
        self.session = session
        connections = max(1, session.configuration.httpMaximumConnectionsPerHost)
        memory.totalCostLimit = memoryLimit
    }

    private func ensureDirectory() {
        guard !directoryReady else { return }
        directoryReady = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// The image if it is already decoded in memory. Never waits.
    public nonisolated func cachedImage(_ ref: ImageRef, width: Int, cornerRadius: Int = 0) -> CGImage? {
        memory.object(forKey: CacheKey(Key(ref: ref, width: width, cornerRadius: cornerRadius)))?.image
    }

    /// The image `width` pixels wide, with its corners cut to `cornerRadius` pixels when that
    /// is above zero. tvOS's focus effect lifts the whole view, so rounded posters need
    /// rounded pixels rather than a clipping view. Concurrent calls for the same image share
    /// one load. Cancelling the calling task throws `CancellationError` at once.
    public func image(_ ref: ImageRef, width: Int, cornerRadius: Int = 0, priority: ArtworkPriority = .visible) async throws -> CGImage {
        let key = Key(ref: ref, width: width, cornerRadius: cornerRadius)
        if let hit = memory.object(forKey: CacheKey(key)) { return hit.image }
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
            if waiter.priority == .visible {
                if let index = diskQueue.firstIndex(where: { $0.load === load }) {
                    diskQueue.append(diskQueue.remove(at: index))
                } else if let index = queue.firstIndex(where: { $0 === load }) {
                    queue.append(queue.remove(at: index))
                }
            }
            return
        }
        let url = server.imageURL(key.ref, maxWidth: key.width)
        if let failed = failures[url] {
            if ContinuousClock.now < failed.expires {
                waiter.continuation.resume(throwing: failed.error)
                return
            }
            failures[url] = nil
        }
        ensureDirectory()
        lastID += 1
        let file = file(for: url)
        let load = Load(key, id: lastID, url: url, file: file)
        load.waiters[id] = waiter
        loading[key] = load

        // Fast path: if the unrounded image at the same width is already in memory, round it
        // through the bounded CPU decode queue without touching disk or network.
        if key.cornerRadius > 0,
           let square = memory.object(forKey: CacheKey(Key(ref: key.ref, width: key.width, cornerRadius: 0)))?.image {
            diskQueue.append((load, .round(square)))
            startDiskReads()
            return
        }

        diskQueue.append((load, .disk))
        startDiskReads()
    }

    /// The load for `key` if it is still the one `token` names, not cancelled or replaced.
    private func current(_ key: Key, _ token: Int) -> Load? {
        loading[key].flatMap { $0.id == token ? $0 : nil }
    }

    private func startDiskReads() {
        while decodingDisk < Self.maxDiskDecodes, !diskQueue.isEmpty {
            let entry = diskQueue.remove(at: diskQueue.lastIndex { $0.load.isVisible } ?? 0)
            let load = entry.load
            let key = load.key
            let file = load.file
            let token = load.id
            let work = entry.work
            let priority: TaskPriority = load.isVisible ? .userInitiated : .utility
            decodingDisk += 1
            load.task = Task.detached(priority: priority) {
                let image: CGImage?
                switch work {
                case .disk:
                    image = Task.isCancelled ? nil : Self.read(file, width: key.width, cornerRadius: key.cornerRadius)
                case .bytes(let data):
                    image = Task.isCancelled ? nil : Self.decode(data, width: key.width, cornerRadius: key.cornerRadius)
                case .round(let square):
                    image = Task.isCancelled ? nil : Self.rounded(square, radius: key.cornerRadius)
                }
                let isFromNetwork: Bool = if case .bytes = work { true } else { false }
                await self.decoded(key, token, image, fromNetwork: isFromNetwork)
            }
        }
    }

    private func decoded(_ key: Key, _ token: Int, _ image: CGImage?, fromNetwork: Bool) {
        decodingDisk -= 1
        if let load = current(key, token) {
            if let image {
                finish(load, .success(image))
            } else if fromNetwork {
                failures[load.url] = (.undecodable, .now + Self.negativeCacheTTL)
                finish(load, .failure(ArtworkError.undecodable))
            } else {
                queue.append(load)
                startFetches()
            }
        }
        startDiskReads()
    }

    private func startFetches() {
        while fetching < connections, !queue.isEmpty {
            let load = queue.remove(at: queue.lastIndex { $0.isVisible } ?? 0)
            let key = load.key
            let url = load.url
            let session = session
            let token = load.id
            let priority: TaskPriority = load.isVisible ? .userInitiated : .utility
            fetching += 1
            load.task = Task.detached(priority: priority) {
                let result: Result<Data, Error>
                do {
                    result = .success(try await Self.fetchBytes(url, session: session))
                } catch {
                    result = .failure(error)
                }
                await self.fetchedBytes(key, token, result)
            }
        }
    }

    private func fetchedBytes(_ key: Key, _ token: Int, _ result: Result<Data, Error>) {
        fetching -= 1
        if let load = current(key, token) {
            switch result {
            case .success(let data):
                enqueueDiskWrite(data, to: load.file)
                diskQueue.append((load, .bytes(data)))
                startDiskReads()
            case .failure(let error):
                if case ArtworkError.badResponse(let status) = error, let status, (400..<500).contains(status) {
                    failures[load.url] = (.badResponse(status: status), .now + Self.negativeCacheTTL)
                }
                finish(load, .failure(error))
            }
        }
        startFetches()
    }

    private func enqueueDiskWrite(_ data: Data, to file: URL) {
        let token = Self.writeSequence.withLock { seq -> UInt64 in
            seq &+= 1
            return seq
        }
        Self.pendingWrites.withLock { $0[file] = (token, data) }
        writesSinceTrim += 1
        let shouldTrim = writesSinceTrim >= 64
        if shouldTrim { writesSinceTrim = 0 }
        let directory = directory
        Self.writeQueue.async {
            try? data.write(to: file, options: .atomic)
            Self.pendingWrites.withLock { map in
                if map[file]?.token == token { map.removeValue(forKey: file) }
            }
            if shouldTrim { Self.trimDiskCache(in: directory) }
        }
    }

    private func finish(_ load: Load, _ result: Result<CGImage, Error>) {
        loading[load.key] = nil
        if case .success(let image) = result {
            memory.setObject(Entry(image), forKey: CacheKey(load.key), cost: image.bytesPerRow * image.height)
        }
        for waiter in load.waiters.values { waiter.continuation.resume(with: result) }
    }

    /// A waiter's task was cancelled. The last one to leave cancels the load and its request.
    private func leave(_ key: Key, id: Int) {
        guard let load = loading[key], let waiter = load.waiters.removeValue(forKey: id) else { return }
        waiter.continuation.resume(throwing: CancellationError())
        guard load.waiters.isEmpty else { return }
        loading[key] = nil
        diskQueue.removeAll { $0.load === load }
        queue.removeAll { $0 === load }
        load.task?.cancel()
    }

    /// The server's bytes for the key's width, shared by every corner radius. Named after the
    /// request without its host, so a change in what the app asks for (a quality, say) fetches
    /// anew, and a new address for the same server does not.
    private func file(for url: URL) -> URL {
        let request = url.path() + "?" + (url.query() ?? "")
        let digest = SHA256.hash(data: Data(request.utf8))
        var hex = [UInt8]()
        hex.reserveCapacity(64)
        for byte in digest {
            hex.append(Self.hexDigits[Int(byte >> 4)])
            hex.append(Self.hexDigits[Int(byte & 0x0F)])
        }
        return directory.appending(path: String(decoding: hex, as: UTF8.self))
    }

    private static func read(_ file: URL, width: Int, cornerRadius: Int) -> CGImage? {
        if let pending = pendingWrites.withLock({ $0[file]?.data }) {
            return decode(pending, width: width, cornerRadius: cornerRadius)
        }
        // Memory-mapped / streamed read via CGImageSourceCreateWithURL avoids copying raw
        // compressed bytes into a heap Data buffer.
        guard let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        if let image = decode(source, width: width, cornerRadius: cornerRadius) { return image }
        try? FileManager.default.removeItem(at: file)
        return nil
    }

    private static func fetchBytes(_ url: URL, session: URLSession) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        try Task.checkCancellation()
        let status = (response as? HTTPURLResponse)?.statusCode
        guard let status, (200..<300).contains(status) else { throw ArtworkError.badResponse(status: status) }
        return data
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

    private static func decode(_ data: Data, width: Int, cornerRadius: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        return decode(source, width: width, cornerRadius: cornerRadius)
    }

    private static func decode(_ source: CGImageSource, width: Int, cornerRadius: Int) -> CGImage? {
        guard !Task.isCancelled,
              let image = downsample(source, width: width, cacheImmediately: cornerRadius == 0)
        else { return nil }
        guard cornerRadius > 0 else { return image }
        guard !Task.isCancelled else { return nil }
        return rounded(image, radius: cornerRadius)
    }

    /// Redraws `image` with transparent rounded corners.
    private static func rounded(_ image: CGImage, radius: Int) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: CGFloat(radius), cornerHeight: CGFloat(radius), transform: nil))
        context.clip()
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// Decodes straight to `width` pixels wide, so a full-size image never sits in memory.
    /// Passes `kCGImageSourceShouldCache: true` alongside `ShouldCacheImmediately` so ImageIO
    /// forces eager off-main-thread decompression instead of deferring decode to Core Animation commit.
    private static func downsample(_ source: CGImageSource, width: Int, cacheImmediately: Bool) -> CGImage? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawWidth = properties[kCGImagePropertyPixelWidth] as? Int,
              let rawHeight = properties[kCGImagePropertyPixelHeight] as? Int,
              rawWidth > 0, rawHeight > 0
        else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? Int) ?? 1
        let rotated = (5...8).contains(orientation)
        let sourceWidth = rotated ? rawHeight : rawWidth
        let sourceHeight = rotated ? rawWidth : rawHeight
        if sourceWidth <= width && orientation == 1 {
            return CGImageSourceCreateImageAtIndex(source, 0, [
                kCGImageSourceShouldCache: cacheImmediately,
                kCGImageSourceShouldCacheImmediately: cacheImmediately,
            ] as CFDictionary)
        }
        let longSide = max(width, Int((Double(width) * Double(sourceHeight) / Double(sourceWidth)).rounded()))
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCache: cacheImmediately,
            kCGImageSourceShouldCacheImmediately: cacheImmediately,
            kCGImageSourceThumbnailMaxPixelSize: longSide,
        ] as CFDictionary)
    }
}
