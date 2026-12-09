import Observation
import SeerrKit
import SwiftUI
import ZenCache
import ZenCore
import ZenDiscover
import ZenLook

/// Home's hero banner: its titles and which one shows. The last list is kept in a small file
/// in the account's cache folder, so the banner is on the first frame after launch; `refresh`
/// asks Seerr what is trending in the background and never holds Home up.
@Observable @MainActor
final class HeroModel {
    var carousel: HeroCarousel

    private let store: LibraryStore
    private let file: URL
    @ObservationIgnored private var generation = 0

    init(store: LibraryStore, file: URL) {
        self.store = store
        self.file = file
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([HeroItem].self, from: $0) }
        carousel = HeroCarousel(items: saved ?? [])
    }

    /// Asks Seerr what is trending and matches it against the cache by TMDB id, or takes the
    /// library's newest titles when Seerr is signed out. A later call wins over one still running.
    func refresh(from seerr: SeerrAccount) async {
        generation += 1
        let generation = generation
        let answer: TrendingAnswer
        if seerr.client == nil {
            answer = .signedOut
        } else if let page = try? await seerr.call({ try await $0.discover(.trending(nil)) }) {
            answer = .titles(page.items)
        } else {
            answer = .failed
        }
        let (store, current) = (store, carousel.items)
        // The cache reads stay off the main thread.
        let items = await Task.detached(priority: .utility) {
            HeroItem.list(
                after: answer, showing: current, onServer: (try? store.fetch(.byTMDB)) ?? [:],
                library: { try? store.fetch(.item($0)) },
                recent: { (try? store.fetch(.recentlyAdded(limit: 100))) ?? [] }
            )
        }.value
        guard generation == self.generation, items != carousel.items else { return }
        withAnimation(HeroBanner.fade) { carousel.replace(with: items) }
        try? JSONEncoder().encode(items).write(to: file, options: .atomic)
    }
}

/// The banner across the top of Home, in the look's hero style. The banner, laid out like the
/// Apple TV app's: a full-bleed backdrop that fades into the rows, the title's logo or name, one
/// line of facts, the overview, a compact More Info button and page dots. Focused, left and right
/// on More Info move between titles. The billboard: taller, with a larger title, Play for a title
/// the server has beside More Info, and no dots; left and right move between the buttons.
/// Either moves on every eight seconds with a crossfade until a button takes focus.
struct HeroBanner: View {
    static let fade = Animation.easeInOut(duration: 0.8)
    private static let interval = Duration.seconds(8)

    /// How far above the banner the backdrop reaches: up to the top of the screen, under the
    /// tab bar, when the banner leads Home; nothing when a preset moved it down among the rows.
    var reach: CGFloat = 0
    /// A button took focus.
    var onFocus: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.showDetails) private var showDetails
    @Environment(\.look) private var look
    @FocusState private var focused: Control?

    private enum Control { case play, info }

    var body: some View {
        let hero = session.hero
        let carousel = hero.carousel
        let billboard = look.hero == .billboard
        if let item = carousel.current {
            VStack(alignment: .leading, spacing: 30) {
                HeroDetails(item: item, large: billboard)
                    .id(item.id)
                    .transition(.opacity)
                HStack(spacing: billboard ? 22 : 34) {
                    if billboard, let media = media(item) {
                        Button { play(media) } label: {
                            Label("Play", systemImage: "play.fill")
                        }
                        .buttonStyle(CompactButtonStyle(prominent: true))
                        .focused($focused, equals: .play)
                        .accessibilityIdentifier("home.hero.play")
                    }
                    // The banner's one focusable control, so Down lands on a row's first card
                    // rather than whichever card sits under the middle of a full-width banner.
                    Button { open(item) } label: {
                        Label("More Info", systemImage: "info.circle")
                    }
                    .buttonStyle(CompactButtonStyle())
                    .focused($focused, equals: .info)
                    .onMoveCommand { direction in
                        guard !billboard else { return }
                        switch direction {
                        case .left: withAnimation(Self.fade) { hero.carousel.move(by: -1) }
                        case .right: withAnimation(Self.fade) { hero.carousel.move(by: 1) }
                        default: break
                        }
                    }
                    .accessibilityIdentifier("home.hero")
                    .accessibilityLabel(item.title)
                    .accessibilityValue([item.badge?.label, "\(carousel.index + 1) of \(carousel.items.count)"].compactMap { $0 }.joined(separator: ", "))
                    if !billboard {
                        PageDots(index: carousel.index, count: carousel.items.count)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .bottomLeading)
            .containerRelativeFrame(.vertical, alignment: .bottomLeading) { height, _ in height * (billboard ? 0.76 : 0.6) }
            // Up from any card in the row below comes back to the banner.
            .focusSection()
            .background {
                HeroBackdrop(artwork: item.backdrop, cache: session.artwork)
                    .padding(.top, -reach)
                    .ignoresSafeArea(edges: .horizontal)
            }
            .onChange(of: focused != nil, initial: true) { _, focused in
                hero.carousel.isFocused = focused
                if focused { onFocus() }
            }
            // Any change (a new title, focus, a new list) starts the wait again.
            .task(id: carousel) {
                guard carousel.advancesOnItsOwn else { return }
                try? await Task.sleep(for: Self.interval)
                guard !Task.isCancelled else { return }
                withAnimation(Self.fade) { hero.carousel.advance() }
            }
            .task(id: carousel.upcoming?.backdrop) {
                if let next = carousel.upcoming?.backdrop { await HeroBackdrop.load(next, cache: session.artwork, priority: .prefetch) }
            }
        }
    }

    /// The server's copy of a title, which Play can start.
    private func media(_ item: HeroItem) -> MediaItem? {
        guard case .library(let id) = item.destination else { return nil }
        return try? session.store.fetch(.item(id))
    }

    /// A movie or episode plays; a show plays its next episode, or opens when there is none.
    private func play(_ media: MediaItem) {
        guard media.kind == .series else { return session.playback.play(item: media) }
        let episodes = (try? session.store.fetch(.episodes(ofSeries: media.id))) ?? []
        if let next = episodes.nextToPlay { session.playback.play(item: next) } else { showDetails(media) }
    }

    private func open(_ item: HeroItem) {
        switch item.destination {
        case .library(let id):
            if let media = try? session.store.fetch(.item(id)) { showDetails(media) }
        case .discover(let title):
            showDetails(title)
        }
    }
}

/// Logo or name, the facts line and the overview of one title.
private struct HeroDetails: View {
    let item: HeroItem
    /// The billboard's larger title and narrower, shorter overview.
    var large = false
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    /// The logo that has loaded; until then the title is text.
    @State private var shownLogo: ImageRef?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            title
            HStack(spacing: 18) {
                Text(facts)
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(theme.text.opacity(0.75))
                if let badge = item.badge { BadgeView(badge: badge) }
            }
            if !item.overview.isEmpty {
                Text(item.overview)
                    .font(.system(size: 26))
                    .foregroundStyle(theme.text.opacity(0.85))
                    .lineLimit(large ? 2 : 3)
                    .frame(maxWidth: large ? 860 : 980, alignment: .leading)
            }
        }
        .shadow(color: .black.opacity(0.35), radius: 12)
    }

    @ViewBuilder
    private var title: some View {
        if let logo = item.logo, shownLogo == logo || session.artwork.cachedImage(logo, width: Self.logoPixels) != nil {
            ArtworkView(ref: logo, pixelWidth: Self.logoPixels, contentMode: .fit, label: item.title)
                .frame(maxWidth: large ? 760 : 560, maxHeight: large ? 240 : 150, alignment: .bottomLeading)
        } else {
            Text(item.title)
                .font(.system(size: large ? 88 : 64, weight: large ? .heavy : .bold))
                .lineLimit(2)
                .frame(maxWidth: 1100, alignment: .leading)
                .task(id: item.logo) {
                    guard let logo = item.logo, (try? await session.artwork.image(logo, width: Self.logoPixels)) != nil else { return }
                    shownLogo = logo
                }
        }
    }

    private static let logoPixels = 1000

    /// "2026  ·  Movie  ·  ★ 7.6".
    private var facts: String {
        var parts = [item.year.map(String.init), item.mediaType == .tv ? "TV Show" : "Movie"].compactMap { $0 }
        if let rating = item.rating { parts.append("★ \(rating.formatted(.number.precision(.fractionLength(1))))") }
        return parts.joined(separator: "  ·  ")
    }
}

/// One dot per title; the current one is a longer bar in the accent.
private struct PageDots: View {
    let index: Int
    let count: Int
    @Environment(\.theme) private var theme

    var body: some View {
        if count > 1 {
            HStack(spacing: 10) {
                ForEach(0..<count, id: \.self) { dot in
                    Capsule()
                        .fill(dot == index ? theme.accent : Color.white.opacity(0.35))
                        .frame(width: dot == index ? 30 : 10, height: 10)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: index)
            .accessibilityHidden(true)
        }
    }
}

/// The backdrop behind the banner, edge to edge and up under the tab bar, fading into the rows
/// below. The image on screen stays until the next one has loaded, then they crossfade.
private struct HeroBackdrop: View {
    /// Decoded at the screen's width in points, as the other full-screen backdrops are.
    private static let pixels = 1920

    let artwork: HeroItem.Artwork
    let cache: ArtworkCache
    @Environment(\.theme) private var theme
    @State private var shown: Shown?

    private struct Shown {
        var artwork: HeroItem.Artwork
        var image: CGImage
    }

    init(artwork: HeroItem.Artwork, cache: ArtworkCache) {
        self.artwork = artwork
        self.cache = cache
        _shown = State(initialValue: Self.cached(artwork, cache: cache).map { Shown(artwork: artwork, image: $0) })
    }

    var body: some View {
        // Filled to the width and pinned to the top, so a backdrop loses its bottom, not its top.
        Color.clear
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    if let shown {
                        Image(decorative: shown.image, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .id(shown.artwork)
                            .transition(.opacity)
                    }
                }
            }
            .clipped()
            .overlay {
                // Keeps the text legible on a bright image.
                LinearGradient(
                    stops: [.init(color: theme.background.opacity(0.75), location: 0), .init(color: .clear, location: 0.6)],
                    startPoint: .leading, endPoint: .trailing
                )
            }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0.5), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
            .task(id: artwork) {
                guard shown?.artwork != artwork, let image = await Self.load(artwork, cache: cache) else { return }
                withAnimation(HeroBanner.fade) { shown = Shown(artwork: artwork, image: image) }
            }
    }

    private static func cached(_ artwork: HeroItem.Artwork, cache: ArtworkCache) -> CGImage? {
        switch artwork {
        case .server(let ref): cache.cachedImage(ref, width: pixels)
        case .remote(let url): RemoteImageCache.shared.cached(url, pixels: pixels)
        }
    }

    /// The decoded image, from memory when it is there. Prefetching leaves it in memory for later.
    @discardableResult
    static func load(_ artwork: HeroItem.Artwork, cache: ArtworkCache, priority: ArtworkPriority = .visible) async -> CGImage? {
        if let hit = cached(artwork, cache: cache) { return hit }
        switch artwork {
        case .server(let ref): return try? await cache.image(ref, width: pixels, priority: priority)
        case .remote(let url): return await RemoteImageCache.shared.image(url, pixels: pixels)
        }
    }
}
