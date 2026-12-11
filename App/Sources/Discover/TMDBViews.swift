import ImageIO
import SeerrKit
import SwiftUI
import Synchronization
import ZenDiscover
import ZenLook

/// A TMDB poster or backdrop, fetched at the smallest TMDB size as wide as it is drawn and decoded
/// at that width. Decoded images stay in memory while the app runs; the shared URLCache keeps the
/// downloaded bytes.
struct RemoteImage: View {
    let image: TMDBImage?
    /// Pixels wide to fetch and decode at: the points it is drawn at, times the screen scale and `growth`.
    let pixelWidth: Int
    /// How much bigger focus draws it.
    var growth: CGFloat = 1

    @Environment(\.theme) private var theme
    @State private var loaded: (url: URL, image: CGImage)?

    var body: some View {
        let url = image?.url(width: pixelWidth)
        let decoded = loaded?.url == url ? loaded?.image : url.flatMap { RemoteImageCache.shared.cached($0, width: pixelWidth) }
        ZStack {
            if let decoded {
                Image(decorative: decoded, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                theme.surface
            }
        }
        .imageCheck(image?.path, decoded, requestedWidth: pixelWidth, growth: growth)
        .task(id: url) {
            guard let url, RemoteImageCache.shared.cached(url, width: pixelWidth) == nil,
                  let decoded = await RemoteImageCache.shared.image(url, width: pixelWidth) else { return }
            loaded = (url, decoded)
        }
    }
}

final class RemoteImageCache: Sendable {
    static let shared = RemoteImageCache()

    private final class Entry: Sendable {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    /// NSCache is thread-safe; reading it without awaiting lets a hit draw in the same frame.
    /// Room for the hero banner's current and next backdrops at 3840 wide (33 MB each) besides posters.
    private nonisolated(unsafe) let memory: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.totalCostLimit = 160 << 20
        return cache
    }()

    /// The image decoded with its longer side `pixels` long, if it is in memory.
    func cached(_ url: URL, pixels: Int) -> CGImage? {
        memory.object(forKey: "\(pixels) \(url.absoluteString)" as NSString)?.image
    }

    /// The image decoded `width` pixels wide, if it is in memory.
    func cached(_ url: URL, width: Int) -> CGImage? {
        memory.object(forKey: "w\(width) \(url.absoluteString)" as NSString)?.image
    }

    /// TMDB's CDN marks images cacheable for a year. Kept on disk, so the hero banner's backdrop
    /// is there at launch, and apart from the server's API traffic on the shared session.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 256 << 20, directory: .cachesDirectory.appending(path: "TMDB"))
        configuration.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: configuration)
    }()

    /// Coalesces concurrent loads for the same (url, size) so e.g. HeroBanner and HeroGlass
    /// never download and decode the same 4K backdrop twice.
    private let inFlight = Mutex<[String: Task<CGImage?, Never>]>([:])

    /// The image decoded with its longer side `pixels` long.
    func image(_ url: URL, pixels: Int) async -> CGImage? {
        await load(url, key: "\(pixels) \(url.absoluteString)") { Self.downsample($0, pixels: pixels) }
    }

    /// The image decoded `width` pixels wide.
    func image(_ url: URL, width: Int) async -> CGImage? {
        await load(url, key: "w\(width) \(url.absoluteString)") { Self.downsample($0, width: width) }
    }

    private func load(_ url: URL, key: String, decode: @escaping @Sendable (Data) -> CGImage?) async -> CGImage? {
        if let hit = memory.object(forKey: key as NSString)?.image { return hit }
        let task: Task<CGImage?, Never> = inFlight.withLock { map in
            if let existing = map[key] { return existing }
            let session = self.session
            let memory = self.memory
            let newTask = Task.detached(priority: .userInitiated) { [weak self] () -> CGImage? in
                defer { self?.inFlight.withLock { _ = $0.removeValue(forKey: key) } }
                guard let (data, response) = try? await session.data(from: url),
                      (response as? HTTPURLResponse)?.statusCode == 200,
                      let image = decode(data)
                else { return nil }
                memory.setObject(Entry(image), forKey: key as NSString, cost: image.bytesPerRow * image.height)
                return image
            }
            map[key] = newTask
            return newTask
        }
        return await task.value
    }

    /// Single-pass decode scaled to `width` pixels wide (avoids creating CGImageSource twice).
    private static func downsample(_ data: Data, width: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let sourceWidth = properties[kCGImagePropertyPixelWidth] as? Int,
              let sourceHeight = properties[kCGImagePropertyPixelHeight] as? Int,
              sourceWidth > 0
        else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? Int) ?? 1
        if sourceWidth <= width && orientation == 1 {
            return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
        let longSide = max(width, Int((Double(width) * Double(sourceHeight) / Double(sourceWidth)).rounded()))
        return downsample(source, pixels: longSide)
    }

    private static func downsample(_ data: Data, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return downsample(source, pixels: pixels)
    }

    private static func downsample(_ source: CGImageSource, pixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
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
