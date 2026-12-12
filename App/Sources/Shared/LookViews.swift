import CoreImage
import SwiftUI
import ZenCache
import ZenCore
import ZenLook

/// Behind every screen: the palette's background, solid or fading across the screen, with a
/// wash of the accent over it when the look asks. Home's focused-backdrop mode draws its own
/// layer on top (`FocusedBackdropView`).
struct LookBackground: View {
    @Environment(\.look) private var look
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            if let end = theme.backgroundEnd {
                LinearGradient(colors: [theme.background, end], startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                theme.background
            }
            if look.background == .accentGradient {
                LinearGradient(
                    stops: [.init(color: theme.accent.opacity(0.45), location: 0), .init(color: theme.accent.opacity(0.08), location: 0.6), .init(color: .clear, location: 1)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            }
        }
        .ignoresSafeArea()
    }
}

extension PosterSize {
    /// Points wide of a card of `shape` in a row.
    func cardWidth(_ shape: CardShape) -> CGFloat {
        switch (shape, self) {
        case (.poster, .small): 185
        case (.poster, .medium): 230
        case (.poster, .large): 285
        case (.landscape, .small): 390
        case (.landscape, .medium): 480
        case (.landscape, .large): 595
        }
    }
}

extension CardShape {
    /// Width over height.
    var aspect: CGFloat {
        switch self {
        case .poster: 2 / 3
        case .landscape: 16 / 9
        }
    }
}

// MARK: Focused backdrop

/// The artwork of whatever card on Home has focus, for the focused-backdrop background.
@Observable @MainActor
final class FocusedArtwork {
    var ref: ImageRef?
}

extension EnvironmentValues {
    /// Set only while the look wants Home's background to follow focus; cards report into it.
    @Entry var focusedArtwork: FocusedArtwork?
}

/// Put inside a card's label: tells `focusedArtwork` when the card takes focus.
struct FocusReporter: View {
    let ref: ImageRef?
    @Environment(\.isFocused) private var isFocused
    @Environment(\.focusedArtwork) private var target

    var body: some View {
        Color.clear.onChange(of: isFocused, initial: true) { _, focused in
            if focused, let target, let ref { target.ref = ref }
        }
    }
}

struct FocusedBackdropView: View {
    let artwork: FocusedArtwork

    var body: some View {
        BlurredArtwork(ref: artwork.ref)
            .overlay(Color.black.opacity(0.55))
            .ignoresSafeArea()
    }
}

/// Artwork blurred once, off the main thread, from a small decode, so the
/// full-screen layer costs nothing per frame. Fades between images.
struct BlurredArtwork: View {
    let ref: ImageRef?
    @Environment(Session.self) private var session
    @State private var shown: Shown?

    private struct Shown: Equatable {
        var ref: ImageRef
        var image: CGImage
    }

    var body: some View {
        ZStack {
            if let shown {
                Image(decorative: shown.image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .id(shown.ref)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(.easeInOut(duration: 0.4), value: shown?.ref)
        .task(id: ref) {
            guard let ref else { return }
            if let hit = Blur.cached(ref) {
                shown = Shown(ref: ref, image: hit)
                return
            }
            // Wait briefly when switching uncached backdrops so fast swipes across a row
            // never decode and blur intermediate cards.
            if shown != nil {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
            }
            if let image = await Blur.image(ref, artwork: session.artwork), !Task.isCancelled {
                shown = Shown(ref: ref, image: image)
            }
        }
    }
}

/// Single shared CoreImage context across blurred backdrops and hero glass to avoid duplicating
/// Metal command queues and shader caches.
enum SharedCI {
    static let context = CIContext(options: [.cacheIntermediates: false])
}

private enum Blur {
    nonisolated(unsafe) private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 40
        return cache
    }()
    @MainActor private static var inFlight: [String: Task<CGImage?, Never>] = [:]

    private static func keyString(_ ref: ImageRef) -> String {
        "\(ref.item.rawValue)/\(ref.kind.rawValue)/\(ref.tag)"
    }

    static func cached(_ ref: ImageRef) -> CGImage? {
        cache.object(forKey: keyString(ref) as NSString)
    }

    @MainActor
    static func image(_ ref: ImageRef, artwork: ArtworkCache) async -> CGImage? {
        let ks = keyString(ref)
        let k = ks as NSString
        if let hit = cache.object(forKey: k) { return hit }
        if let existing = inFlight[ks] { return await existing.value }
        let task = Task<CGImage?, Never> {
            defer { inFlight[ks] = nil }
            // 160 px wide with sigma 6 matches 320 px sigma 12 visually at 1/4 the pixels.
            guard let small = try? await artwork.image(ref, width: 160) else { return nil }
            guard let blurred = await Task.detached(priority: .userInitiated, operation: { blur(small) }).value else { return nil }
            cache.setObject(blurred, forKey: k)
            return blurred
        }
        inFlight[ks] = task
        return await task.value
    }

    private static func blur(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: 6).cropped(to: input.extent)
        return SharedCI.context.createCGImage(output, from: input.extent)
    }
}
