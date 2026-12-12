import SeerrKit
import SwiftUI
import ZenCache
import ZenCore
import ZenLook

/// Artwork decoded at the pixel size it is drawn at. A memory-cache hit draws in
/// the same frame; a miss loads off the main thread and fills in when ready.
struct ArtworkView: View {
    let ref: ImageRef?
    /// Pixels wide to decode at: the points it is drawn at, times the screen scale and `growth`.
    let pixelWidth: Int
    /// How much bigger focus draws it.
    var growth: CGFloat = 1
    var contentMode = ContentMode.fill
    /// What VoiceOver reads for the image; without one, the image is decorative.
    var label: String?
    /// Runs once the image is on screen.
    var shown: () -> Void = {}

    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var loaded: Loaded?

    private struct Loaded {
        var ref: ImageRef
        var width: Int
        var image: CGImage
    }

    private struct TaskKey: Equatable {
        var ref: ImageRef?
        var width: Int
    }

    var body: some View {
        let image = (loaded?.ref == ref && loaded?.width == pixelWidth)
            ? loaded?.image
            : ref.flatMap { session.artwork.cachedImage($0, width: pixelWidth) }
        ZStack {
            if let image {
                (label.map { Image(image, scale: 1, label: Text($0)) } ?? Image(decorative: image, scale: 1))
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if contentMode == .fill {
                theme.surface
            }
        }
        .imageCheck(ref?.checkID, image, requestedWidth: pixelWidth, growth: growth, fill: contentMode == .fill)
        .task(id: TaskKey(ref: ref, width: pixelWidth)) {
            guard let ref else { return }
            if let hit = session.artwork.cachedImage(ref, width: pixelWidth) {
                // Another view may have loaded it after this body drew the placeholder.
                if loaded?.ref != ref || loaded?.width != pixelWidth {
                    loaded = Loaded(ref: ref, width: pixelWidth, image: hit)
                }
                return shown()
            }
            guard let image = try? await session.artwork.image(ref, width: pixelWidth) else { return }
            loaded = Loaded(ref: ref, width: pixelWidth, image: image)
            shown()
        }
    }
}

/// Opens an item's details page, or a TMDB title's page, from anywhere inside a browse
/// stack, such as a context menu or the hero banner. Equatable by identity so storing it once
/// per `BrowseStack` prevents spurious environment invalidation across every card.
struct ShowDetailsAction: Sendable, Equatable {
    private let id = UUID()
    var perform: @MainActor @Sendable (any Hashable & Sendable) -> Void = { _ in }
    @MainActor func callAsFunction(_ item: MediaItem) { perform(item) }
    @MainActor func callAsFunction(_ title: DiscoverTitle) { perform(title) }
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

extension EnvironmentValues {
    @Entry var showDetails = ShowDetailsAction()
}

// MARK: Card style

/// How the look draws one row's cards: the artwork's shape and size, where the title goes,
/// the corners and what focus does. Every card on a row of cards draws through `CardFace`.
struct CardStyle: Equatable {
    var shape: CardShape
    var width: CGFloat
    var captions: Captions
    var radius: CGFloat
    var focus: FocusEffect
    /// How far a growing card scales: as far as it can without reaching its neighbours.
    var growth: CGFloat

    init(_ look: Preset, shape: CardShape, width: CGFloat, captions: Captions) {
        self.shape = shape
        self.width = width
        self.captions = captions
        radius = look.corners.radius
        focus = look.focus
        growth = min(1.08, 1 + 2 * (look.spacing.cards - 6) / width)
    }

    /// The cards of `kind`'s rows. Continue Watching and Next Up always say what they are, under
    /// the still, whatever the look does with other rows' titles.
    init(_ look: Preset, _ kind: RowKind) {
        let shape = kind.shape
        self.init(look, shape: shape, width: look.posterSize.cardWidth(shape), captions: kind == .resume ? .under : look.captions)
    }

    var height: CGFloat { width / shape.aspect }

    /// How much bigger focus draws the artwork: tvOS's lift, or the border's growth.
    var focusScale: CGFloat {
        switch focus {
        case .lift: liftScale(CGSize(width: width, height: height))
        case .border: growth
        case .outline: 1
        }
    }

    /// How far focus grows the artwork past its foot, which the caption under it moves down by.
    var focusOverhang: CGFloat { height * (focusScale - 1) / 2 }

    /// Pixels wide to decode the artwork at, on a screen of `scale`, so it stays sharp when focused.
    func pixelWidth(_ scale: CGFloat) -> Int { Int((width * scale * focusScale).rounded(.up)) }
}

/// How much tvOS's lift grows artwork drawn at `size` points: its longer side by 42 points, in
/// SwiftUI's `hoverEffect(.highlight)` and UIKit's `adjustsImageWhenAncestorFocused` alike.
/// Measured on the Apple TV 4K simulator: posters 160 to 240 points wide grow 1.18 to 1.11 times,
/// landscape cards 340 to 420 points wide 1.12 to 1.10 times.
func liftScale(_ size: CGSize) -> CGFloat {
    1 + 42 / max(size.width, size.height)
}

/// The artwork with its badges, title and focus effect, laid out as `style` says.
struct CardFace<Artwork: View, Badges: View>: View {
    let style: CardStyle
    let title: String
    var subtitle: String?
    /// The title reads in the primary text colour, as on cards that play.
    var prominent = false
    @ViewBuilder var artwork: Artwork
    @ViewBuilder var badges: Badges
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            artwork
                .frame(width: style.width, height: style.height)
                .overlay { badges }
                .overlay(alignment: .bottomLeading) {
                    if style.captions == .inside { inside }
                }
                .clipShape(RoundedRectangle(cornerRadius: style.radius, style: .continuous))
                .modifier(FocusMark(style: style))
            if style.captions == .under {
                // Moved, not laid out again, in its own leaf view so focus moves never
                // re-evaluate CardFace, ArtworkView, or badges.
                FocusedCaption(overhang: style.focusOverhang) { under }
            }
        }
    }

    private var under: some View {
        VStack(alignment: .leading, spacing: prominent ? 4 : 2) {
            Text(title)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(prominent ? theme.text : theme.secondaryText)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 21))
                    .foregroundStyle(prominent ? theme.secondaryText : theme.secondaryText.opacity(0.8))
            }
        }
        .lineLimit(1)
        .frame(width: style.width, alignment: .leading)
    }

    /// The title over a dark fade at the foot of the artwork.
    private var inside: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: style.shape == .poster ? 22 : 25, weight: .bold))
                .lineLimit(2)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .padding(.top, 40)
        .frame(width: style.width, alignment: .leading)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom))
    }
}

/// Shifts a caption below the artwork clear of focus growth, isolating `@Environment(\.isFocused)`
/// from `CardFace` and `ArtworkView`.
struct FocusedCaption<Content: View>: View {
    let overhang: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        if overhang > 0 {
            Shifted(overhang: overhang, content: content)
        } else {
            content
        }
    }

    private struct Shifted: View {
        let overhang: CGFloat
        let content: Content
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            content
                .offset(y: isFocused ? overhang : 0)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

/// What focus does to a card's artwork: tvOS's lift, a border round it, or a ring a little away.
/// In `.lift` mode, `@Environment(\.isFocused)` is never read so focus moves cause zero SwiftUI
/// body re-evaluations on the CPU.
private struct FocusMark: ViewModifier {
    let style: CardStyle

    func body(content: Content) -> some View {
        switch style.focus {
        case .lift:
            content.hoverEffect(.highlight)
        case .border:
            content.modifier(BorderFocusMark(style: style))
        case .outline:
            content.modifier(OutlineFocusMark(style: style))
        }
    }
}

private struct BorderFocusMark: ViewModifier {
    let style: CardStyle
    @Environment(\.isFocused) private var isFocused
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        // The artwork grows, not the caption, which keeps its line with the row's others.
        content
            .overlay {
                RoundedRectangle(cornerRadius: style.radius, style: .continuous)
                    .strokeBorder(theme.text, lineWidth: isFocused ? 4 : 0)
            }
            .scaleEffect(isFocused ? style.growth : 1)
            .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

private struct OutlineFocusMark: ViewModifier {
    let style: CardStyle
    @Environment(\.isFocused) private var isFocused
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .overlay {
                // Only while focused: even at no opacity, a ring outside the card would widen the
                // card's frame for VoiceOver and the focus engine by its 9 points a side.
                if isFocused {
                    RoundedRectangle(cornerRadius: style.radius + 7, style: .continuous)
                        .strokeBorder(theme.text, lineWidth: 4)
                        .padding(-9)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: isFocused)
    }
}

extension View {
    /// tvOS's borderless style for the lift, which draws it; a plain press otherwise, so the
    /// card's own border or ring is the only mark of focus.
    @ViewBuilder
    func cardButtonStyle(_ style: CardStyle) -> some View {
        if style.focus == .lift {
            buttonStyle(.borderless)
        } else {
            buttonStyle(CardPress())
        }
    }
}

private struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

// MARK: Rows

/// A titled row of cards that scrolls sideways, spaced and titled as the look says.
struct CardRow<Content: View>: View {
    let title: String
    let id: String
    @ViewBuilder var content: Content
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(theme.rowTitleFont)
                .foregroundStyle(theme.rowTitleColor)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: theme.cardSpacing) {
                    content
                }
                // Room for a focused poster's lift, which grows it 21 points each way.
                .padding(.vertical, 22)
            }
            .scrollClipDisabled()
        }
        .focusSection()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }
}

// MARK: Cards

/// A movie, show or episode on a row of titles, in the look's card shape; opens the details page.
struct ItemCard: View {
    let item: MediaItem
    var kind = RowKind.titles
    /// How many of a show's new episodes the card stands for, in Recently Added.
    /// Above one, the card is the show: captioned with the count, opening the show.
    var newEpisodes = 1
    @Environment(Session.self) private var session
    @Environment(\.showDetails) private var showDetails
    @Environment(\.displayScale) private var scale
    @Environment(\.look) private var look

    var body: some View {
        let style = CardStyle(look, kind)
        Button(action: open) {
            CardFace(style: style, title: title, subtitle: subtitle) {
                ArtworkView(ref: style.shape == .poster ? item.posterRef : item.landscapeRef, pixelWidth: style.pixelWidth(scale), growth: style.focusScale)
            } badges: {
                ZStack {
                    WatchedBadge(item: item).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    ProgressBar(progress: item.progress).padding(12).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
            .background {
                if look.background == .focusedBackdrop { FocusReporter(ref: item.backdropRef) }
            }
        }
        .cardButtonStyle(style)
        .accessibilityLabel([title, subtitle].compactMap { $0 }.joined(separator: ", "))
    }

    /// An episode wears its series' poster, so it is captioned with the series.
    private var title: String { item.episode?.seriesName ?? item.name }

    private var subtitle: String? {
        newEpisodes > 1 ? "\(newEpisodes) new episodes" : item.episodeLabel
    }

    private func open() {
        guard newEpisodes > 1, let series = item.episode?.seriesID else { return showDetails(item) }
        if let show = try? session.store.fetch(.item(series)) { showDetails(show) }
    }
}

/// A card for Continue Watching and Next Up. Selecting it opens the item's details page (an
/// episode's show, at that episode), which offers Resume or Play; playing at once is one long press away.
struct ResumeCard: View {
    let item: MediaItem
    @Environment(Session.self) private var session
    @Environment(\.showDetails) private var showDetails
    @Environment(\.displayScale) private var scale
    @Environment(\.look) private var look

    var body: some View {
        let style = CardStyle(look, .resume)
        Button { showDetails(item) } label: {
            CardFace(style: style, title: item.episode?.seriesName ?? item.name, subtitle: subtitle, prominent: true) {
                ArtworkView(ref: item.landscapeRef, pixelWidth: style.pixelWidth(scale), growth: style.focusScale)
            } badges: {
                VStack(alignment: .trailing, spacing: 8) {
                    if let timeline {
                        Text(timeline)
                            .font(.system(size: 20, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.7), radius: 4)
                    }
                    ProgressBar(progress: item.progress)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            .background {
                if look.background == .focusedBackdrop { FocusReporter(ref: item.backdropRef) }
            }
        }
        .cardButtonStyle(style)
        .accessibilityLabel(item.name)
        .contextMenu {
            Button(item.userData.isInProgress ? "Resume" : "Play") { session.playback.play(item: item) }
            Button("Mark as Watched") { Task { try? await session.setPlayed(true, item) } }
        }
    }

    /// "S1:E5 – Woof" for an episode; a movie says how long is left, or its year.
    private var subtitle: String {
        if let episode = item.episode, let number = episode.number {
            return "\(episode.season.map { "S\($0):E\(number)" } ?? "E\(number)") – \(item.name)"
        }
        let left = item.progress != nil ? item.runtime.map { "\(Format.runtime($0 - item.userData.position)) left" } : nil
        return left ?? item.year.map(String.init) ?? ""
    }

    /// "16:09 / 29:09" over the still of something part-watched.
    private var timeline: String? {
        guard item.progress != nil, let runtime = item.runtime else { return nil }
        return "\(Format.timestamp(item.userData.position)) / \(Format.timestamp(runtime))"
    }
}

/// An episode in a series' list: still, number and title, runtime, progress. Selecting it plays.
/// The episode the details page is on wears a ring.
struct EpisodeCard: View {
    let episode: MediaItem
    var isSelected = false
    @Environment(Session.self) private var session
    @Environment(\.displayScale) private var scale
    @Environment(\.look) private var look

    var body: some View {
        let style = CardStyle(look, shape: .landscape, width: 400, captions: .under)
        Button { session.playback.play(item: episode) } label: {
            CardFace(style: style, title: title, subtitle: episode.runtime.map(Format.runtime) ?? " ", prominent: true) {
                ArtworkView(ref: episode.landscapeRef, pixelWidth: style.pixelWidth(scale), growth: style.focusScale)
            } badges: {
                ZStack {
                    if isSelected {
                        RoundedRectangle(cornerRadius: style.radius, style: .continuous).strokeBorder(.white, lineWidth: 4)
                    }
                    WatchedBadge(item: episode).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    ProgressBar(progress: episode.progress).padding(14).frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .cardButtonStyle(style)
        .accessibilityLabel(episode.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(episode.userData.played ? "Watched" : "")
        .contextMenu {
            Button(episode.userData.played ? "Mark as Unwatched" : "Mark as Watched") {
                Task { try? await session.setPlayed(!episode.userData.played, episode) }
            }
        }
    }

    private var title: String {
        [episode.episode?.number.map { "\($0)." }, episode.name].compactMap { $0 }.joined(separator: " ")
    }
}

/// A rank on a Top 10 row: a tall outlined numeral that the poster beside it overlaps.
/// Rendered once per (rank, height, palette) into a cached UIImage instead of 9× stacked Text
/// views inside a `.drawingGroup()` Metal offscreen texture.
struct RankNumber: View {
    let rank: Int
    /// The poster's height; the numeral stands as tall.
    let height: CGFloat
    @Environment(\.look) private var look

    var body: some View {
        let image = Self.cachedImage(rank: rank, height: height, palette: look.palette)
        Image(uiImage: image)
            .frame(height: height, alignment: .bottom)
            .fixedSize()
            .accessibilityHidden(true)
    }

    @MainActor private static var cache: [String: UIImage] = [:]

    @MainActor
    private static func cachedImage(rank: Int, height: CGFloat, palette: Palette) -> UIImage {
        let key = "\(rank)_\(Int(height.rounded()))_\(palette.rawValue)"
        if let hit = cache[key] { return hit }
        let text = "\(rank)" as NSString
        let font = UIFont.monospacedDigitSystemFont(ofSize: height * 0.92, weight: .heavy)
        let strokeColor = palette.secondaryText.uiColor
        let fillColor = palette.background.uiColor
        let strokeAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .strokeColor: strokeColor,
            .foregroundColor: fillColor,
            .strokeWidth: -5.0,
        ]
        let measured = text.size(withAttributes: strokeAttrs)
        let size = CGSize(width: ceil(measured.width) + 12, height: ceil(height))
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let rect = CGRect(x: 6, y: size.height - measured.height, width: measured.width, height: measured.height)
            text.draw(in: rect, withAttributes: strokeAttrs)
        }
        if cache.count >= 40 { cache.removeAll(keepingCapacity: true) }
        cache[key] = image
        return image
    }
}

struct ProgressBar: View {
    let progress: Double?
    @Environment(\.theme) private var theme

    var body: some View {
        if let progress {
            Capsule()
                .fill(.black.opacity(0.45))
                .overlay {
                    ProgressFill(progress: progress)
                        .fill(theme.accent)
                }
                .frame(height: 6)
        }
    }
}

private struct ProgressFill: Shape {
    let progress: Double

    func path(in rect: CGRect) -> Path {
        let width = max(0, min(rect.width, rect.width * progress))
        return Path(roundedRect: CGRect(x: 0, y: 0, width: width, height: rect.height), cornerRadius: rect.height / 2)
    }
}

struct WatchedBadge: View {
    let item: MediaItem

    var body: some View {
        if item.userData.played {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 30))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.black, .white)
                .padding(12)
        }
    }
}
