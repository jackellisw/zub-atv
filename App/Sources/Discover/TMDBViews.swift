import ImageIO
import SeerrKit
import SwiftUI
import ZenDiscover
import ZenLook

/// A TMDB poster or backdrop, decoded at the size it is drawn. Decoded images stay in memory
/// while the app runs; the shared URLCache keeps the downloaded bytes.
struct RemoteImage: View {
    let url: URL?
    /// The longer side, in pixels, to decode at.
    let pixels: Int

    @Environment(\.theme) private var theme
    @State private var loaded: (url: URL, image: CGImage)?

    var body: some View {
        let image = loaded?.url == url ? loaded?.image : url.flatMap { RemoteImageCache.shared.cached($0, pixels: pixels) }
        ZStack {
            if let image {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
            } else {
                theme.surface
            }
        }
        .task(id: url) {
            guard let url, RemoteImageCache.shared.cached(url, pixels: pixels) == nil,
                  let image = await RemoteImageCache.shared.image(url, pixels: pixels) else { return }
            loaded = (url, image)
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
    private nonisolated(unsafe) let memory: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.totalCostLimit = 96 << 20
        return cache
    }()

    func cached(_ url: URL, pixels: Int) -> CGImage? {
        memory.object(forKey: "\(pixels) \(url.absoluteString)" as NSString)?.image
    }

    /// TMDB's CDN marks images cacheable for a year. Kept on disk, so the hero banner's backdrop
    /// is there at launch, and apart from the server's API traffic on the shared session.
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 256 << 20, directory: .cachesDirectory.appending(path: "TMDB"))
        return URLSession(configuration: configuration)
    }()

    func image(_ url: URL, pixels: Int) async -> CGImage? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let image = await Task.detached(operation: { Self.downsample(data, pixels: pixels) }).value
        else { return nil }
        memory.setObject(Entry(image), forKey: "\(pixels) \(url.absoluteString)" as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    private static func downsample(_ data: Data, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// A TMDB title's poster with its badge; opens the title, which is the server's details
/// page when the server has it.
struct TMDBPosterCard: View {
    let title: DiscoverTitle
    let badge: TitleBadge?

    @Environment(\.displayScale) private var scale
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look

    var body: some View {
        let width = look.posterSize.homePosterWidth
        NavigationLink(value: title) {
            VStack(alignment: .leading, spacing: 14) {
                RemoteImage(url: title.poster?.url(.w342), pixels: Int(width * 1.5 * scale))
                    .frame(width: width, height: width * 1.5)
                    .overlay {
                        if title.poster == nil {
                            Text(title.title).font(.system(size: 24, weight: .semibold)).multilineTextAlignment(.center).padding(16)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if let badge { BadgeView(badge: badge).padding(10) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .hoverEffect(.highlight)
                if look.captions != .hidden {
                    Text(title.title)
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                        .frame(width: width, alignment: .leading)
                }
            }
        }
        .buttonStyle(.borderless)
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
