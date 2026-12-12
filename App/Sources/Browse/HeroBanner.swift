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
    /// Then fills in what the trending list leaves out of titles the server lacks.
    /// `region` picks whose age certificate shows.
    func refresh(from seerr: SeerrAccount, region: String) async {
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
        // Batch all SQLite lookups off the main thread in a couple of queries instead of N+1.
        let items = await Task.detached(priority: .utility) {
            let onServer = (try? store.fetch(.byTMDB)) ?? [:]
            var prefetched: [ItemID: MediaItem] = [:]
            var recentItems: [MediaItem]?
            if case .titles(let titles) = answer {
                let ids = titles.compactMap { onServer[$0.tmdbKey] }
                prefetched = (try? store.fetch(.items(ids: ids))) ?? [:]
            }
            func loadRecent() -> [MediaItem] {
                if let recentItems { return recentItems }
                let loaded = (try? store.fetch(.recentlyAdded(limit: 100))) ?? []
                recentItems = loaded
                let seriesIDs = Array(Set(loaded.compactMap { $0.episode?.seriesID }.filter { prefetched[$0] == nil }))
                if !seriesIDs.isEmpty, let shows = try? store.fetch(.items(ids: seriesIDs)) {
                    prefetched.merge(shows) { _, new in new }
                }
                return loaded
            }
            return HeroItem.list(
                after: answer, showing: current, onServer: onServer,
                library: { prefetched[$0] ?? (try? store.fetch(.item($0))) },
                recent: loadRecent
            )
        }.value
        let earlier = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let shown = items.map { $0.keepingFacts(of: earlier[$0.id]) }
        guard generation == self.generation else { return }
        if shown != carousel.items {
            withAnimation(HeroBanner.fade) { carousel.replace(with: shown) }
            save(shown)
        }
        await addFacts(from: seerr, regions: [region, "GB", "US"], generation: generation)
    }

    /// Seerr's details and ratings for each title the server lacks, fetched together. A title
    /// whose fetches fail stays as it was. The new facts ease in and are saved, so the next
    /// launch shows them at once.
    private func addFacts(from seerr: SeerrAccount, regions: [String], generation: Int) async {
        guard let client = seerr.client else { return }
        let titles = carousel.items.compactMap(\.discoverTitle)
        guard !titles.isEmpty else { return }
        let facts = await withTaskGroup(of: (String, TitleDetails?, TitleRatings?).self) { group in
            for title in titles {
                group.addTask {
                    async let details = try? client.details(title.mediaType, tmdbID: title.tmdbID)
                    async let ratings = try? client.ratings(title.mediaType, tmdbID: title.tmdbID)
                    return (title.id, await details, await ratings)
                }
            }
            var facts: [String: (TitleDetails?, TitleRatings?)] = [:]
            for await (id, details, ratings) in group { facts[id] = (details, ratings) }
            return facts
        }
        guard generation == self.generation else { return }
        let items = carousel.items.map { item in
            facts[item.id].map { item.adding(details: $0.0, ratings: $0.1, regions: regions) } ?? item
        }
        guard items != carousel.items else { return }
        withAnimation(.easeInOut(duration: 0.4)) { carousel.replace(with: items) }
        save(items)
    }

    private func save(_ items: [HeroItem]) {
        let file = file
        Task.detached(priority: .utility) {
            try? JSONEncoder().encode(items).write(to: file, options: .atomic)
        }
    }
}

/// The banner across the top of Home, in the look's hero style. It covers almost the whole screen
/// from the top edge, under the navigation: below it only the first row's title and a sliver of its
/// cards show, so the banner leads.
/// The banner: the title's logo or name at the bottom left, a line of facts, two lines of
/// overview and the ratings; page dots at the foot and, while it has focus, chevrons at the edges.
/// The text is its one focusable control: Select opens the title, left and right move between
/// titles. The billboard adds Play, for a title the server has, beside More Info, and drops the
/// dots; left and right move between its buttons. Either moves on every eight seconds with a
/// crossfade until it takes focus. Behind it all, Home's `HeroGlass` wears the backdrop's colour.
struct HeroBanner: View {
    static let fade = Animation.easeInOut(duration: 0.7)
    private static let interval = Duration.seconds(8)
    /// How far down the screen the banner reaches from the top edge, of tvOS's 1080 points: enough
    /// that the first row shows only its title and a sliver of its cards. (A container-relative
    /// frame would measure the scroll view inside its insets.)
    private static let depth: CGFloat = 970

    /// How far above the banner the backdrop reaches: up to the top of the screen, under the
    /// tab bar, when the banner leads Home; nothing when a preset moved it down among the rows.
    var reach: CGFloat = 0
    /// A control took focus.
    var onFocus: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.showDetails) private var showDetails
    @Environment(\.look) private var look
    @Environment(\.displayScale) private var scale
    @FocusState private var focused: Control?

    private enum Control { case banner, play, info }

    var body: some View {
        let hero = session.hero
        let carousel = hero.carousel
        let billboard = look.hero == .billboard
        if let item = carousel.current {
            Group {
                if billboard {
                    VStack(alignment: .leading, spacing: 34) {
                        HeroDetails(item: item, large: true)
                            .id(item.id)
                            .transition(.opacity)
                        buttons(item)
                    }
                    .padding(.bottom, 40)
                } else {
                    // The text takes focus, but laid out only 360 points wide, drawing on past
                    // that: Down goes to the card below the focused frame's middle, which is then
                    // the row's first card rather than whichever sits under the middle of the text.
                    Button { open(item) } label: {
                        HeroDetails(item: item)
                            .id(item.id)
                            .transition(.opacity)
                            .frame(width: 1100, alignment: .leading)
                            .frame(width: 360, alignment: .leading)
                    }
                    .buttonStyle(QuietPress())
                    .focused($focused, equals: .banner)
                    .onMoveCommand { direction in
                        switch direction {
                        case .left: withAnimation(Self.fade) { hero.carousel.move(by: -1) }
                        case .right: withAnimation(Self.fade) { hero.carousel.move(by: 1) }
                        default: break
                        }
                    }
                    .modifier(HeroAccessibility(item: item, carousel: carousel))
                    .padding(.bottom, 72)
                }
            }
            .frame(maxWidth: .infinity, minHeight: Self.depth - reach, maxHeight: Self.depth - reach, alignment: .bottomLeading)
            .overlay(alignment: .bottom) {
                if !billboard { PageDots(index: carousel.index, count: carousel.items.count).padding(.bottom, 18) }
            }
            .overlay {
                // Centred on the whole banner, up under the tab bar, so they sit clear of the title.
                // Only mounted while focused so idle glass circles aren't composited on every Home frame.
                if !billboard, focused == .banner {
                    Chevrons()
                        .padding(.top, -reach)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: focused == .banner)
            // Up from any card in the row below comes back to the banner.
            .focusSection()
            .background {
                HeroBackdrop(artwork: item.backdrop, cache: session.artwork, pixels: HeroBackdrop.pixels(scale))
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
            // The next title's backdrop and glass, ready before it shows, so both crossfade at once.
            .task(id: carousel.upcoming?.backdrop) {
                guard let next = carousel.upcoming?.backdrop else { return }
                let pixels = HeroBackdrop.pixels(scale)
                await HeroBackdrop.load(next, cache: session.artwork, pixels: pixels, priority: .prefetch)
                _ = await HeroGlass.glass(for: next, cache: session.artwork, pixels: pixels)
            }
        }
    }

    private func buttons(_ item: HeroItem) -> some View {
        HStack(spacing: 22) {
            if case .library(let id) = item.destination {
                Button {
                    if let media = try? session.store.fetch(.item(id)) { play(media) }
                } label: {
                    Label("Play", systemImage: "play.fill")
                }
                .buttonStyle(CompactButtonStyle(prominent: true))
                .focused($focused, equals: .play)
                .accessibilityIdentifier("home.hero.play")
            }
            Button { open(item) } label: {
                Label("More Info", systemImage: "info.circle")
            }
            .buttonStyle(CompactButtonStyle())
            .focused($focused, equals: .info)
            .modifier(HeroAccessibility(item: item, carousel: session.hero.carousel))
        }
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

/// What VoiceOver and the UI tests read on the banner's focusable control: the title, its badge
/// and where it is among the banner's titles.
private struct HeroAccessibility: ViewModifier {
    let item: HeroItem
    let carousel: HeroCarousel

    func body(content: Content) -> some View {
        content
            .accessibilityIdentifier("home.hero")
            .accessibilityLabel(item.title)
            .accessibilityValue([item.badge?.label, "\(carousel.index + 1) of \(carousel.items.count)"].compactMap { $0 }.joined(separator: ", "))
    }
}

/// A focusable control that draws no focus of its own: the banner's chevrons show it instead.
private struct QuietPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Logo or name, the facts line, the overview and the ratings of one title.
private struct HeroDetails: View {
    let item: HeroItem
    /// The billboard's larger title.
    var large = false
    @Environment(Session.self) private var session
    @Environment(\.displayScale) private var scale

    /// The logo that has loaded; until then the title is text.
    @State private var shownLogo: ImageRef?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            title
                .padding(.bottom, 6)
            FactsLine(item: item)
            if !item.overview.isEmpty {
                Text(item.overview)
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2)
                    .frame(maxWidth: 1080, alignment: .leading)
            }
            Scores(item: item)
        }
        .foregroundStyle(.white)
    }

    private var logoSize: CGSize { large ? CGSize(width: 720, height: 230) : CGSize(width: 620, height: 200) }
    private var logoPixels: Int { Int(logoSize.width * scale) }

    @ViewBuilder
    private var title: some View {
        if let logo = item.logo, shownLogo == logo || session.artwork.cachedImage(logo, width: logoPixels) != nil {
            ArtworkView(ref: logo, pixelWidth: logoPixels, contentMode: .fit, label: item.title)
                .frame(maxWidth: logoSize.width, maxHeight: logoSize.height, alignment: .bottomLeading)
        } else {
            Text(item.title)
                .font(.system(size: large ? 88 : 76, weight: .heavy))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: 1100, alignment: .leading)
                .task(id: item.logo) {
                    guard let logo = item.logo, (try? await session.artwork.image(logo, width: logoPixels)) != nil else { return }
                    shownLogo = logo
                }
        }
    }
}

/// "★ 7.6 | 2026 | Drama | [PG-13]": the rating, year, genre and certificate, as far as they are known.
private struct FactsLine: View {
    let item: HeroItem

    var body: some View {
        // The genre, or the kind of title, is always there; the others join it with a bar.
        HStack(spacing: 16) {
            if let rating = item.rating {
                Image(systemName: "star.fill").foregroundStyle(Color(red: 0.98, green: 0.78, blue: 0.25))
                    .padding(.trailing, -8)
                Text(String(format: "%.1f", rating))
                bar
            }
            if let year = item.year {
                Text(String(year))
                bar
            }
            Text(item.genre ?? (item.mediaType == .tv ? "TV Show" : "Movie"))
            if let certificate = item.officialRating, !certificate.isEmpty {
                bar
                Text(certificate)
                    .font(.system(size: 20, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.85), lineWidth: 2))
            }
        }
        .font(.system(size: 26, weight: .semibold))
    }

    private var bar: some View { Text("|").foregroundStyle(.white.opacity(0.5)) }
}

/// The critics' score, TMDB's and IMDb's, as text badges, and whether the server has the title.
private struct Scores: View {
    let item: HeroItem

    var body: some View {
        let critics = item.criticRating.map { "\(Int($0.rounded()))%" }
        let tmdb = item.tmdbRating.map { String(format: "%.1f", $0) }
        let imdb = item.imdbRating.map { String(format: "%.1f", $0) }
        if critics != nil || tmdb != nil || imdb != nil || item.badge != nil {
            HStack(spacing: 24) {
                if let critics { ScoreBadge(source: "Critics", score: critics) }
                if let tmdb { ScoreBadge(source: "TMDB", score: tmdb) }
                if let imdb { ScoreBadge(source: "IMDb", score: imdb) }
                if let badge = item.badge { BadgeView(badge: badge) }
            }
        }
    }
}

private struct ScoreBadge: View {
    let source: String
    let score: String

    var body: some View {
        HStack(spacing: 10) {
            Text(source.uppercased())
                .font(.system(size: 15, weight: .heavy))
                .kerning(0.6)
                .foregroundStyle(.black.opacity(0.85))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.88)))
            Text(score)
                .font(.system(size: 23, weight: .semibold).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }
}

/// One dot per title, centred on a glass tray; the current one is a longer white bar.
private struct PageDots: View {
    let index: Int
    let count: Int

    var body: some View {
        if count > 1 {
            HStack(spacing: 10) {
                ForEach(0..<count, id: \.self) { dot in
                    Capsule()
                        .fill(.white.opacity(dot == index ? 0.95 : 0.4))
                        .frame(width: dot == index ? 28 : 9, height: 9)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            .animation(.easeInOut(duration: 0.3), value: index)
            .accessibilityHidden(true)
        }
    }
}

/// Left and right chevrons near the screen's edges, while the banner has focus.
private struct Chevrons: View {
    var body: some View {
        HStack {
            chevron("chevron.left")
            Spacer()
            chevron("chevron.right")
        }
        // Out past the safe area, near the screen's edges.
        .padding(.horizontal, -56)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func chevron(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(.white.opacity(0.9))
            .frame(width: 58, height: 58)
            .glassEffect(.regular, in: .circle)
    }
}

/// The backdrop behind the banner, edge to edge and up under the tab bar. Its left and bottom
/// thin out into Home's glass, which is the same picture blurred. The image on screen stays
/// until the next one has loaded, then they crossfade.
struct HeroBackdrop: View {
    /// Decoded at the screen's width in pixels: 3840 on a 4K TV.
    static func pixels(_ scale: CGFloat) -> Int { Int(1920 * scale) }

    let artwork: HeroItem.Artwork
    let cache: ArtworkCache
    let pixels: Int
    @State private var shown: Shown?

    private struct Shown {
        var artwork: HeroItem.Artwork
        var image: CGImage
    }

    init(artwork: HeroItem.Artwork, cache: ArtworkCache, pixels: Int) {
        self.artwork = artwork
        self.cache = cache
        self.pixels = pixels
        _shown = State(initialValue: Self.cached(artwork, cache: cache, pixels: pixels).map { Shown(artwork: artwork, image: $0) })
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
                            .imageCheck(shown.artwork.checkID, shown.image, requestedWidth: pixels)
                            .id(shown.artwork)
                            .transition(.opacity)
                    }
                }
            }
            .clipped()
            // Single scrim behind the text + subtle left-edge shade, avoiding a second 4K `.mask` pass.
            .overlay {
                ZStack {
                    LinearGradient(colors: [.black.opacity(0.58), .clear], startPoint: .bottomLeading, endPoint: UnitPoint(x: 0.62, y: 0.35))
                    LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.38)], startPoint: .leading, endPoint: .trailing)
                }
            }
            .mask {
                LinearGradient(stops: [.init(color: .black, location: 0.55), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
            .task(id: artwork) {
                guard shown?.artwork != artwork, let image = await Self.load(artwork, cache: cache, pixels: pixels) else { return }
                withAnimation(HeroBanner.fade) { shown = Shown(artwork: artwork, image: image) }
            }
    }

    static func cached(_ artwork: HeroItem.Artwork, cache: ArtworkCache, pixels: Int) -> CGImage? {
        switch artwork {
        case .server(let ref): cache.cachedImage(ref, width: pixels)
        case .remote(let url): RemoteImageCache.shared.cached(url, pixels: pixels)
        }
    }

    /// The decoded image, from memory when it is there. Prefetching leaves it in memory for later.
    @discardableResult
    static func load(_ artwork: HeroItem.Artwork, cache: ArtworkCache, pixels: Int, priority: ArtworkPriority = .visible) async -> CGImage? {
        if let hit = cached(artwork, cache: cache, pixels: pixels) { return hit }
        switch artwork {
        case .server(let ref): return try? await cache.image(ref, width: pixels, priority: priority)
        case .remote(let url): return await RemoteImageCache.shared.image(url, pixels: pixels, priority: priority)
        }
    }
}

extension HeroItem.Artwork {
    /// Names the backdrop in the image check's log, and its glass in memory.
    var checkID: String {
        switch self {
        case .server(let ref): "hero/\(ref.checkID)/\(ref.tag)"
        case .remote(let url): "hero/\(url.lastPathComponent)"
        }
    }
}
