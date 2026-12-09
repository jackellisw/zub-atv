import SeerrKit
import SwiftUI
import ZenCache
import ZenCore
import ZenLook

/// Artwork decoded at the pixel size it is drawn at. A memory-cache hit draws in
/// the same frame; a miss loads off the main thread and fills in when ready.
struct ArtworkView: View {
    let ref: ImageRef?
    /// Pixels wide to decode at.
    let pixelWidth: Int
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
        var image: CGImage
    }

    var body: some View {
        let image = loaded?.ref == ref ? loaded?.image : ref.flatMap { session.artwork.cachedImage($0, width: pixelWidth) }
        ZStack {
            if let image {
                (label.map { Image(image, scale: 1, label: Text($0)) } ?? Image(decorative: image, scale: 1))
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if contentMode == .fill {
                theme.surface
            }
        }
        .task(id: ref) {
            guard let ref else { return }
            if let hit = session.artwork.cachedImage(ref, width: pixelWidth) {
                // Another view may have loaded it after this body drew the placeholder.
                if loaded?.ref != ref { loaded = Loaded(ref: ref, image: hit) }
                return shown()
            }
            guard let image = try? await session.artwork.image(ref, width: pixelWidth) else { return }
            loaded = Loaded(ref: ref, image: image)
            shown()
        }
    }
}

/// Opens an item's details page, or a TMDB title's page, from anywhere inside a browse
/// stack, such as a context menu or the hero banner.
struct ShowDetailsAction: Sendable {
    var perform: @MainActor @Sendable (any Hashable & Sendable) -> Void = { _ in }
    @MainActor func callAsFunction(_ item: MediaItem) { perform(item) }
    @MainActor func callAsFunction(_ title: DiscoverTitle) { perform(title) }
}

extension EnvironmentValues {
    @Entry var showDetails = ShowDetailsAction()
}

/// 2:3 poster with the title under it, unless the look hides titles; opens the details page.
struct PosterCard: View {
    let item: MediaItem
    var width: CGFloat = 240
    /// How many of a show's new episodes the card stands for, in Recently Added.
    /// Above one, the card is the show: captioned with the count, opening the show.
    var newEpisodes = 1
    @Environment(Session.self) private var session
    @Environment(\.showDetails) private var showDetails
    @Environment(\.displayScale) private var scale
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 14) {
                ArtworkView(ref: item.posterRef, pixelWidth: Int(width * scale))
                    .frame(width: width, height: width * 1.5)
                    .overlay(alignment: .topTrailing) { WatchedBadge(item: item) }
                    .overlay(alignment: .bottom) { ProgressBar(progress: item.progress).padding(12) }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .hoverEffect(.highlight)
                if look.captions != .hidden {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(theme.secondaryText)
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: 21))
                                .foregroundStyle(theme.secondaryText.opacity(0.8))
                        }
                    }
                    .lineLimit(1)
                    .frame(width: width, alignment: .leading)
                }
            }
            .background { FocusReporter(ref: item.backdropRef) }
        }
        .buttonStyle(.borderless)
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

/// 16:9 card for Continue Watching and Next Up. Selecting it plays at once;
/// the details page is one long press away.
struct LandscapeCard: View {
    let item: MediaItem
    var width: CGFloat = 420
    @Environment(Session.self) private var session
    @Environment(\.showDetails) private var showDetails
    @Environment(\.displayScale) private var scale
    @Environment(\.theme) private var theme

    var body: some View {
        Button { session.playback.play(item: item) } label: {
            VStack(alignment: .leading, spacing: 14) {
                ArtworkView(ref: item.landscapeRef, pixelWidth: Int(width * scale))
                    .frame(width: width, height: width * 9 / 16)
                    .overlay(alignment: .bottom) { ProgressBar(progress: item.progress).padding(14) }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .hoverEffect(.highlight)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.episode?.seriesName ?? item.name)
                        .font(.system(size: 24, weight: .medium))
                    Text(subtitle)
                        .font(.system(size: 21))
                        .foregroundStyle(theme.secondaryText)
                }
                .lineLimit(1)
                .frame(width: width, alignment: .leading)
            }
            .background { FocusReporter(ref: item.backdropRef) }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(item.name)
        .contextMenu {
            Button("Go to \(item.kind == .episode ? "Show" : "Details")") { openDetails() }
            Button("Mark as Watched") { Task { try? await session.setPlayed(true, item) } }
        }
    }

    private var subtitle: String {
        let left = item.progress != nil ? item.runtime.map { "\(Format.runtime($0 - item.userData.position)) left" } : nil
        if let label = item.episodeLabel {
            return [label, item.name, left].compactMap { $0 }.joined(separator: " · ")
        }
        return left ?? item.year.map(String.init) ?? ""
    }

    private func openDetails() {
        guard let series = item.episode?.seriesID else { return showDetails(item) }
        if let show = try? session.store.fetch(.item(series)) { showDetails(show) }
    }
}

/// An episode in a series' list: still, number and title, runtime, progress. Selecting it plays.
struct EpisodeCard: View {
    let episode: MediaItem
    var width: CGFloat = 400
    @Environment(Session.self) private var session
    @Environment(\.displayScale) private var scale
    @Environment(\.theme) private var theme

    var body: some View {
        Button { session.playback.play(item: episode) } label: {
            VStack(alignment: .leading, spacing: 14) {
                ArtworkView(ref: episode.landscapeRef, pixelWidth: Int(width * scale))
                    .frame(width: width, height: width * 9 / 16)
                    .overlay(alignment: .topTrailing) { WatchedBadge(item: episode) }
                    .overlay(alignment: .bottom) { ProgressBar(progress: episode.progress).padding(14) }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .hoverEffect(.highlight)
                VStack(alignment: .leading, spacing: 4) {
                    Text([episode.episode?.number.map { "\($0)." }, episode.name].compactMap { $0 }.joined(separator: " "))
                        .font(.system(size: 24, weight: .medium))
                    Text(episode.runtime.map(Format.runtime) ?? " ")
                        .font(.system(size: 21))
                        .foregroundStyle(theme.secondaryText)
                }
                .lineLimit(1)
                .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(episode.name)
        .contextMenu {
            Button(episode.userData.played ? "Mark as Unwatched" : "Mark as Watched") {
                Task { try? await session.setPlayed(!episode.userData.played, episode) }
            }
        }
    }
}

struct ProgressBar: View {
    let progress: Double?
    @Environment(\.theme) private var theme

    var body: some View {
        if let progress {
            Capsule()
                .fill(.black.opacity(0.45))
                .frame(height: 6)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(theme.accent).frame(width: proxy.size.width * progress)
                    }
                }
        }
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
