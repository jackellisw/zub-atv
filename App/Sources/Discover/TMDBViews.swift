import ImageIO
import SeerrKit
import SwiftUI
import Synchronization
import ZenCache
import ZenDiscover
import ZenLook

/// A TMDB poster or backdrop, fetched at the smallest TMDB size as wide as it is drawn and decoded
/// at that width. Decoded images stay in memory while the app runs; a dedicated URLCache keeps the
/// downloaded bytes.
struct RemoteImage: View {
    let image: TMDBImage?
    /// Pixels wide to fetch and decode at: the points it is drawn at, times the screen scale and `growth`.
    let pixelWidth: Int
    /// How much bigger focus draws it.
    var growth: CGFloat = 1

    @Environment(\.theme) private var theme
    @State private var loaded: Loaded?

    private struct Loaded {
        var url: URL
        var width: Int
        var image: CGImage
    }

    private struct TaskKey: Equatable {
        var url: URL?
        var width: Int
    }

    var body: some View {
        let url = image?.url(width: pixelWidth)
        let decoded = (loaded?.url == url && loaded?.width == pixelWidth)
            ? loaded?.image
            : url.flatMap { RemoteImageCache.shared.cached($0, width: pixelWidth) }
        ZStack {
            if let decoded {
                Image(decorative: decoded, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                theme.surface
            }
        }
        .imageCheck(image?.path, decoded, requestedWidth: pixelWidth, growth: growth)
        .task(id: TaskKey(url: url, width: pixelWidth)) {
            guard let url else { return }
            if let hit = RemoteImageCache.shared.cached(url, width: pixelWidth) {
                if loaded?.url != url || loaded?.width != pixelWidth {
                    loaded = Loaded(url: url, width: pixelWidth, image: hit)
                }
                return
            }
            guard let decoded = await RemoteImageCache.shared.image(url, width: pixelWidth) else { return }
            loaded = Loaded(url: url, width: pixelWidth, image: decoded)
        }
    }
}

final class RemoteImageCache: Sendable {
    static let shared = RemoteImageCache()

    private struct Key: Hashable, Sendable {
        var url: URL
        var size: Int
        var byWidth: Bool
    }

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

    /// Thread-safe wrapper around the two separate `NSCache`s so 4K hero backdrops never evict posters.
    private final class MemoryStore: @unchecked Sendable {
        let posters: NSCache<CacheKey, Entry> = {
            let cache = NSCache<CacheKey, Entry>()
            cache.totalCostLimit = 96 << 20
            return cache
        }()

        let heroes: NSCache<CacheKey, Entry> = {
            let cache = NSCache<CacheKey, Entry>()
            cache.totalCostLimit = 72 << 20
            return cache
        }()

        func object(for key: Key) -> CGImage? {
            let cache = key.size >= 1500 ? heroes : posters
            return cache.object(forKey: CacheKey(key))?.image
        }

        func store(_ image: CGImage, for key: Key) {
            let cache = key.size >= 1500 ? heroes : posters
            cache.setObject(Entry(image), forKey: CacheKey(key), cost: image.bytesPerRow * image.height)
        }
    }

    private let memory = MemoryStore()

    /// The image decoded with its longer side `pixels` long, if it is in memory.
    func cached(_ url: URL, pixels: Int) -> CGImage? {
        memory.object(for: Key(url: url, size: pixels, byWidth: false))
    }

    /// The image decoded `width` pixels wide, if it is in memory.
    func cached(_ url: URL, width: Int) -> CGImage? {
        memory.object(for: Key(url: url, size: width, byWidth: true))
    }

    /// TMDB's CDN marks images cacheable for a year. Kept on disk, so the hero banner's backdrop
    /// is there at launch, and apart from the server's API traffic on the shared session.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 256 << 20, directory: .cachesDirectory.appending(path: "TMDB"))
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    /// Bounded CPU decode queue + cancellable coalesced loader so scrolling Discover/Library
    /// cancels off-screen loads and never oversubscribes CPU cores with 40 simultaneous JPEG decodes.
    private actor Loader {
        private struct Waiter {
            var continuation: CheckedContinuation<CGImage?, Never>
            var priority: ArtworkPriority
        }

        private final class Load {
            let key: Key
            let id: Int
            var waiters: [Int: Waiter] = [:]
            var task: Task<Void, Never>?
            var isVisible: Bool { waiters.values.contains { $0.priority == .visible } }
            init(_ key: Key, id: Int) { self.key = key; self.id = id }
        }

        private static let maxDecodes = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 1))
        private static let maxFetches = 8

        private let session: URLSession
        private let storeImage: @Sendable (Key, CGImage) -> Void
        private var loading: [Key: Load] = [:]
        private var fetchQueue: [Load] = []
        private var fetching = 0
        private var decodeQueue: [(load: Load, data: Data)] = []
        private var decoding = 0
        private var lastID = 0

        init(session: URLSession, storeImage: @escaping @Sendable (Key, CGImage) -> Void) {
            self.session = session
            self.storeImage = storeImage
        }

        func load(_ key: Key, priority: ArtworkPriority) async -> CGImage? {
            if Task.isCancelled { return nil }
            lastID += 1
            let id = lastID
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    join(key, id: id, Waiter(continuation: continuation, priority: priority))
                }
            } onCancel: {
                Task { await self.leave(key, id: id) }
            }
        }

        private func join(_ key: Key, id: Int, _ waiter: Waiter) {
            if let load = loading[key] {
                load.waiters[id] = waiter
                if waiter.priority == .visible {
                    if let idx = decodeQueue.firstIndex(where: { $0.load === load }) {
                        decodeQueue.append(decodeQueue.remove(at: idx))
                    } else if let idx = fetchQueue.firstIndex(where: { $0 === load }) {
                        fetchQueue.append(fetchQueue.remove(at: idx))
                    }
                }
                return
            }
            lastID += 1
            let load = Load(key, id: lastID)
            load.waiters[id] = waiter
            loading[key] = load
            fetchQueue.append(load)
            startFetches()
        }

        private func current(_ key: Key, _ token: Int) -> Load? {
            loading[key].flatMap { $0.id == token ? $0 : nil }
        }

        private func startFetches() {
            while fetching < Self.maxFetches, !fetchQueue.isEmpty {
                let load = fetchQueue.remove(at: fetchQueue.lastIndex { $0.isVisible } ?? 0)
                let key = load.key
                let token = load.id
                let session = session
                let priority: TaskPriority = load.isVisible ? .userInitiated : .utility
                fetching += 1
                load.task = Task.detached(priority: priority) {
                    let data: Data?
                    if let (bytes, response) = try? await session.data(from: key.url),
                       !Task.isCancelled,
                       (response as? HTTPURLResponse)?.statusCode == 200 {
                        data = bytes
                    } else {
                        data = nil
                    }
                    await self.fetched(key, token, data)
                }
            }
        }

        private func fetched(_ key: Key, _ token: Int, _ data: Data?) {
            fetching -= 1
            if let load = current(key, token) {
                if let data {
                    decodeQueue.append((load, data))
                    startDecodes()
                } else {
                    finish(load, nil)
                }
            }
            startFetches()
        }

        private func startDecodes() {
            while decoding < Self.maxDecodes, !decodeQueue.isEmpty {
                let entry = decodeQueue.remove(at: decodeQueue.lastIndex { $0.load.isVisible } ?? 0)
                let load = entry.load
                let key = load.key
                let token = load.id
                let data = entry.data
                let priority: TaskPriority = load.isVisible ? .userInitiated : .utility
                decoding += 1
                load.task = Task.detached(priority: priority) {
                    let image: CGImage?
                    if Task.isCancelled {
                        image = nil
                    } else if key.byWidth {
                        image = RemoteImageCache.downsample(data, width: key.size)
                    } else {
                        image = RemoteImageCache.downsample(data, pixels: key.size)
                    }
                    await self.decoded(key, token, image)
                }
            }
        }

        private func decoded(_ key: Key, _ token: Int, _ image: CGImage?) {
            decoding -= 1
            if let load = current(key, token) {
                finish(load, image)
            }
            startDecodes()
        }

        private func finish(_ load: Load, _ image: CGImage?) {
            loading[load.key] = nil
            if let image { storeImage(load.key, image) }
            for waiter in load.waiters.values { waiter.continuation.resume(returning: image) }
        }

        private func leave(_ key: Key, id: Int) {
            guard let load = loading[key], let waiter = load.waiters.removeValue(forKey: id) else { return }
            waiter.continuation.resume(returning: nil)
            guard load.waiters.isEmpty else { return }
            loading[key] = nil
            fetchQueue.removeAll { $0 === load }
            decodeQueue.removeAll { $0.load === load }
            load.task?.cancel()
        }
    }

    private let loader: Loader

    private init() {
        let memory = memory
        loader = Loader(session: session) { key, image in
            memory.store(image, for: key)
        }
    }

    /// The image decoded with its longer side `pixels` long.
    func image(_ url: URL, pixels: Int, priority: ArtworkPriority = .visible) async -> CGImage? {
        let key = Key(url: url, size: pixels, byWidth: false)
        if let hit = memory.object(for: key) { return hit }
        return await loader.load(key, priority: priority)
    }

    /// The image decoded `width` pixels wide.
    func image(_ url: URL, width: Int, priority: ArtworkPriority = .visible) async -> CGImage? {
        let key = Key(url: url, size: width, byWidth: true)
        if let hit = memory.object(for: key) { return hit }
        return await loader.load(key, priority: priority)
    }

    /// Single-pass decode scaled to `width` pixels wide (avoids creating CGImageSource twice).
    fileprivate static func downsample(_ data: Data, width: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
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
                kCGImageSourceShouldCache: true,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        }
        let longSide = max(width, Int((Double(width) * Double(sourceHeight) / Double(sourceWidth)).rounded()))
        return downsample(source, pixels: longSide)
    }

    fileprivate static func downsample(_ data: Data, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return downsample(source, pixels: pixels)
    }

    private static func downsample(_ source: CGImageSource, pixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCache: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// A TMDB title in the look's card shape, with its badge; opens the title, which is the
/// server's details page when the server has it.
struct TMDBCard: View {
    let title: DiscoverTitle
    let badge: TitleBadge?
    var kind = RowKind.titles

    @Environment(\.displayScale) private var scale
    @Environment(\.look) private var look

    var body: some View {
        let style = CardStyle(look, kind)
        NavigationLink(value: title) {
            CardFace(style: style, title: title.title) {
                RemoteImage(image: style.shape == .poster ? title.poster : title.backdrop ?? title.poster, pixelWidth: style.pixelWidth(scale), growth: style.focusScale)
                    .overlay {
                        if title.poster == nil, title.backdrop == nil {
                            Text(title.title).font(.system(size: 24, weight: .semibold)).multilineTextAlignment(.center).padding(16)
                        }
                    }
            } badges: {
                if let badge {
                    BadgeView(badge: badge).padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
        }
        .cardButtonStyle(style)
        .accessibilityLabel(title.title)
        .accessibilityValue(badge?.label ?? "")
    }
}

/// "In Library", "Requested", "Processing", "Available".
struct BadgeView: View {
    let badge: TitleBadge
    @Environment(\.theme) private var theme

    var body: some View {
        Label(badge.label, systemImage: symbol)
            .font(.system(size: 19, weight: .bold))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(badge == .onServer ? theme.onAccent : theme.text)
            .background(Capsule().fill(badge == .onServer ? theme.accent : Color.black.opacity(0.72)))
    }

    private var symbol: String {
        switch badge {
        case .onServer, .available: "checkmark"
        case .partlyAvailable: "circle.lefthalf.filled"
        case .requested: "clock"
        case .processing: "arrow.down.circle"
        }
    }
}
