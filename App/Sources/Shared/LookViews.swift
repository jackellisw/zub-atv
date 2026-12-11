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

extension View {
    /// Put on a section's root scroll view. Under the side menu, tvOS answers Back on a scrolled
    /// page by scrolling to the top and leaving focus where it was; a lazy stack then drops the
    /// focused row, focus is lost, and the next Back leaves the app instead of opening the menu.
    /// So while the page is scrolled, Back scrolls it to the top and moves focus to its first
    /// control; at the top, Back is tvOS's own and opens the menu.
    func backReachesSideMenu() -> some View {
        modifier(BackReachesSideMenu())
    }
}

private struct BackReachesSideMenu: ViewModifier {
    @Environment(\.look) private var look
    @Environment(\.resetFocus) private var resetFocus
    @Namespace private var page
    @State private var position = ScrollPosition(edge: .top)
    @State private var scrolled = false

    func body(content: Content) -> some View {
        if look.navigation == .sideMenu {
            content
                .scrollPosition($position)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top > 1
                } action: { _, value in
                    if scrolled != value { scrolled = value }
                }
                .focusScope(page)
                .onExitCommand(perform: back)
        } else {
            content
        }
    }

    /// Nil hands Back to tvOS.
    private var back: (() -> Void)? {
        guard look.navigation == .sideMenu, scrolled else { return nil }
        return {
            withAnimation { position.scrollTo(edge: .top) }
            resetFocus(in: page)
        }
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

private enum Blur {
    private static let context = CIContext(options: [.cacheIntermediates: false])
    nonisolated(unsafe) private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 40
        return cache
    }()

    private static func key(_ ref: ImageRef) -> NSString {
        "\(ref.item.rawValue)/\(ref.kind.rawValue)/\(ref.tag)" as NSString
    }

    static func cached(_ ref: ImageRef) -> CGImage? {
        cache.object(forKey: key(ref))
    }

    @MainActor
    static func image(_ ref: ImageRef, artwork: ArtworkCache) async -> CGImage? {
        let k = key(ref)
        if let hit = cache.object(forKey: k) { return hit }
        // 160 px wide with sigma 6 matches 320 px sigma 12 visually at 1/4 the pixels.
        guard let small = try? await artwork.image(ref, width: 160) else { return nil }
        guard let blurred = await Task.detached(priority: .userInitiated, operation: { blur(small) }).value else { return nil }
        cache.setObject(blurred, forKey: k)
        return blurred
    }

    private static func blur(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let output = input.clampedToExtent().applyingGaussianBlur(sigma: 6).cropped(to: input.extent)
        return context.createCGImage(output, from: input.extent)
    }
}
