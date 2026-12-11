import CoreImage
import SwiftUI
import ZenCache
import ZenDiscover
import ZenLook

/// Home's background while the hero banner shows: the banner's backdrop blurred into frosted
/// glass at the top, fading into the backdrop's own colour behind the rows. When the banner
/// changes title, the glass crossfades with it. Each backdrop's glass is made once, off the main
/// thread, from a 64-pixel-wide copy, and kept; the rows never redraw for it.
struct HeroGlass: View {
    @Environment(Session.self) private var session
    @Environment(\.displayScale) private var scale
    @State private var shown: Shown?

    private struct Shown {
        var artwork: HeroItem.Artwork
        var glass: Glass
    }

    var body: some View {
        let artwork = session.hero.carousel.current?.backdrop
        ZStack {
            if let shown {
                GlassLayer(glass: shown.glass)
                    .id(shown.artwork)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
        .task(id: artwork) {
            guard let artwork, shown?.artwork != artwork,
                  let glass = await Self.glass(for: artwork, cache: session.artwork, pixels: HeroBackdrop.pixels(scale))
            else { return }
            withAnimation(HeroBanner.fade) { shown = Shown(artwork: artwork, glass: glass) }
        }
    }

    /// The glass for a backdrop: from memory, else made from the decoded backdrop, which the
    /// banner has loaded or is loading at `pixels` wide. Coalesces concurrent requests.
    @MainActor
    static func glass(for artwork: HeroItem.Artwork, cache: ArtworkCache, pixels: Int) async -> Glass? {
        let keyString = artwork.checkID
        let key = keyString as NSString
        if let hit = made.object(forKey: key) { return hit }
        if let existing = inFlight[keyString] { return await existing.value }
        let task = Task<Glass?, Never> {
            defer { inFlight[keyString] = nil }
            guard let backdrop = await HeroBackdrop.load(artwork, cache: cache, pixels: pixels),
                  let glass = await Task.detached(priority: .utility, operation: { Glass(backdrop) }).value
            else { return nil }
            made.setObject(glass, forKey: key)
            return glass
        }
        inFlight[keyString] = task
        return await task.value
    }

    @MainActor private static var inFlight: [String: Task<Glass?, Never>] = [:]

    /// A few kilobytes each.
    nonisolated(unsafe) private static let made: NSCache<NSString, Glass> = {
        let cache = NSCache<NSString, Glass>()
        cache.countLimit = 24
        return cache
    }()
}

/// What the glass draws for one backdrop: the picture shrunk and blurred, and its colour.
final class Glass: Sendable {
    let blurred: CGImage
    let tint: Tint

    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Draws `backdrop` into 64 pixels across, reads its colour from those pixels and blurs them.
    /// Nil only if Core Graphics cannot make the small copy.
    init?(_ backdrop: CGImage) {
        let width = 64
        let height = max(1, Int((Double(backdrop.height) / Double(backdrop.width) * Double(width)).rounded()))
        guard let small = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: Self.sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        small.interpolationQuality = .medium
        small.draw(backdrop, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = small.data, let image = small.makeImage() else { return nil }
        tint = Tint(rgbaBuffer: UnsafeBufferPointer(start: pixels.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
        let input = CIImage(cgImage: image)
        let soft = input.clampedToExtent().applyingGaussianBlur(sigma: 2.5).cropped(to: input.extent)
        guard let blurred = Self.context.createCGImage(soft, from: input.extent) else { return nil }
        self.blurred = blurred
    }
}

/// The glass itself: the tint as a light-to-deep wash, the blurred picture over its top half,
/// and the deep tone gathering towards the bottom of the screen, where the rows sit.
private struct GlassLayer: View {
    let glass: Glass

    var body: some View {
        let glow = glass.tint.toned(brightness: 0.42, saturation: 0.45).color
        let deep = glass.tint.toned(brightness: 0.15, saturation: 0.42).color
        ZStack {
            LinearGradient(colors: [glow, deep], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.8))
            Image(decorative: glass.blurred, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped()
                .opacity(0.8)
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0.3), .init(color: .clear, location: 0.85)], startPoint: .top, endPoint: .bottom)
                }
            // Some of the deep tone even at the top, so white text reads on a bright picture's glass.
            LinearGradient(
                stops: [.init(color: deep.opacity(0.4), location: 0), .init(color: deep.opacity(0.8), location: 0.7), .init(color: deep, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
        }
    }
}

extension Tint {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}
