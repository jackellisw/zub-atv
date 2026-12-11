import SwiftUI
import ZenCache
import ZenCore
import ZenLook

/// A movie, show or episode, laid out like the Apple TV app: title, one line
/// of facts, overview and a row of compact buttons, over the look's details
/// variant (full-bleed backdrop, poster beside a blurred backdrop, or plain).
/// A show adds its seasons and episodes below. More Like This and Cast & Crew come last,
/// fetched as the page opens and kept for the session (`DetailsExtras`); the file's
/// format badges join the facts line once they arrive.
struct DetailsView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look
    @Environment(\.displayScale) private var scale
    @State private var item: MediaItem
    @State private var seasons: [MediaItem]
    @State private var episodes: [MediaItem]
    @State private var nextEpisode: MediaItem?
    @State private var episodesBySeason: [ItemID: [MediaItem]]
    private let initialRevision: UInt64
    @State private var failure: String?
    /// The logo that has loaded; until then the title is text.
    @State private var shownLogo: ImageRef?
    /// The first fetch of the page's extras has finished, so empty rows are really empty.
    @State private var extrasSettled = false
    /// Scrolled past the hero, so the backdrop dims under the rows.
    @State private var scrolledDown = false
    /// Asking before a whole show is marked watched or unwatched.
    @State private var confirmingShow = false
    /// Where the page's theme song is looked for.
    @State private var themeSources: [ThemeSource] = []

    init(item: MediaItem, store: LibraryStore) {
        _item = State(initialValue: item)
        initialRevision = store.currentRevision
        // Read before the first frame in a single SQLite transaction, so focus lands on Play
        // rather than on whichever button existed before the episodes loaded.
        let initialSeasons: [MediaItem]
        let initialEpisodes: [MediaItem]
        if item.kind == .series,
           let pair = try? store.fetch(.seasons(of: item.id), .episodes(ofSeries: item.id)) {
            initialSeasons = pair.0
            initialEpisodes = pair.1
        } else {
            initialSeasons = []
            initialEpisodes = []
        }
        _seasons = State(initialValue: initialSeasons)
        _episodes = State(initialValue: initialEpisodes)
        _nextEpisode = State(initialValue: initialEpisodes.nextToPlay)
        _episodesBySeason = State(initialValue: Self.groupEpisodes(initialEpisodes))
    }

    private static func groupEpisodes(_ episodes: [MediaItem]) -> [ItemID: [MediaItem]] {
        var grouped: [ItemID: [MediaItem]] = [:]
        for episode in episodes {
            if let seasonID = episode.episode?.seasonID {
                grouped[seasonID, default: []].append(episode)
            }
        }
        return grouped
    }

    /// What Play starts: the item itself, or a show's next episode.
    private var target: MediaItem? {
        item.kind == .series ? nextEpisode : item
    }

    /// Format badges describe the file Play starts: a show's next episode, else its first.
    private var mediaID: ItemID? {
        item.kind == .series ? (nextEpisode ?? episodes.first)?.id : item.id
    }

    private var extrasKey: [ItemID?] { [item.id, mediaID] }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 40) {
                hero
                    .containerRelativeFrame(.vertical, alignment: look.details == .backdrop ? .bottomLeading : .leading) { height, _ in
                        item.kind == .series ? height * 0.88 : height
                    }
                if !seasons.isEmpty {
                    SeasonsSection(seasons: seasons, episodesBySeason: episodesBySeason, initial: target?.episode?.seasonID) { season in
                        setPlayed(!season.userData.played, season)
                    }
                }
                moreLikeThis
                castAndCrew
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 300 } action: { _, down in
            if scrolledDown != down { scrolledDown = down }
        }
        .background {
            backdrop.overlay {
                theme.background.opacity(scrolledDown ? 0.75 : 0).ignoresSafeArea()
            }
            .animation(.easeOut(duration: 0.3), value: scrolledDown)
        }
        .toolbar(.hidden, for: .tabBar)
        .onAppear { ArtworkClock.shared?.detailsAppeared() }
        .themeSong(themeSources)
        .task(id: item.id) { themeSources = await session.themeSources(for: item) }
        .task(id: item.id) {
            let id = item.id
            if item.kind == .series {
                async let watchItem: Void = followChanges(.item(id), initial: item, since: initialRevision) {
                    if let value = $0, value != item { item = value }
                }
                async let watchSeasons: Void = followChanges(.seasons(of: id), initial: seasons, since: initialRevision) {
                    if $0 != seasons { seasons = $0 }
                }
                async let watchEpisodes: Void = followChanges(.episodes(ofSeries: id), initial: episodes, since: initialRevision) {
                    if $0 != episodes {
                        episodes = $0
                        nextEpisode = $0.nextToPlay
                        episodesBySeason = Self.groupEpisodes($0)
                    }
                }
                _ = await (watchItem, watchSeasons, watchEpisodes)
            } else {
                await followChanges(.item(id), initial: item, since: initialRevision) {
                    if let value = $0, value != item { item = value }
                }
            }
        }
        .task(id: extrasKey) {
            let extras = session.extras
            async let details: Void = extras.loadDetails(item: item.id, media: mediaID)
            async let similar: Void = hasSimilar ? extras.loadSimilar(to: item.id) : ()
            _ = await (details, similar)
            extrasSettled = true
        }
        .task(id: target?.id) {
            if let target { session.playback.prefetch(item: target) }
        }
    }

    // MARK: Extras

    /// Movies and shows have look-alikes; an episode's would be other shows' episodes.
    private var hasSimilar: Bool { item.kind != .episode }

    @ViewBuilder
    private var moreLikeThis: some View {
        let similar = session.extras.similar[item.id]
        if hasSimilar, similar.map({ !$0.isEmpty }) ?? !extrasSettled {
            Shelf(title: "More Like This", id: "details.similar", loading: similar == nil) {
                ForEach(similar ?? []) { ItemCard(item: $0) }
            } placeholder: {
                PosterPlaceholder()
            }
        }
    }

    @ViewBuilder
    private var castAndCrew: some View {
        let people = session.extras.people[item.id]
        if people.map({ !$0.isEmpty }) ?? !extrasSettled {
            Shelf(title: "Cast & Crew", id: "details.cast", loading: people == nil) {
                ForEach(people ?? [], id: \.self) { PersonCard(person: $0) }
            } placeholder: {
                PersonPlaceholder()
            }
        }
    }

    /// Applies each new result of `query` until the page goes away, without duplicating the
    /// initial synchronous read. A failed read ends the updates; the page keeps what it shows.
    @MainActor
    private func followChanges<Value>(_ query: LibraryQuery<Value>, initial: Value, since: UInt64, _ apply: @MainActor (Value) -> Void) async {
        do {
            for try await value in session.store.observeChanges(to: query, initial: initial, since: since) {
                apply(value)
            }
        } catch {}
    }

    // MARK: Hero

    @ViewBuilder
    private var hero: some View {
        if look.details == .poster {
            HStack(alignment: .center, spacing: 72) {
                ArtworkView(ref: item.posterRef, pixelWidth: Int(400 * scale))
                    .frame(width: 400, height: 600)
                    .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius + 4, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
                heroText
            }
        } else {
            heroText
        }
    }

    private var heroText: some View {
        VStack(alignment: .leading, spacing: 22) {
            title
            if let series = item.episode?.seriesName, let label = item.episodeLabel {
                Text("\(series) · \(label)")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
            }
            facts
            if let overview = item.overview, !overview.isEmpty {
                Text(overview)
                    .font(.system(size: 27))
                    .foregroundStyle(theme.text.opacity(0.85))
                    .lineLimit(3)
                    .frame(maxWidth: 1050, alignment: .leading)
            }
            actions.padding(.top, 12)
            if let failure {
                Text(failure).foregroundStyle(theme.warning)
            }
        }
        .padding(.bottom, 20)
    }

    /// The logo when there is one, with the name in its place until it loads.
    @ViewBuilder
    private var title: some View {
        if let logo = item.logoRef, look.details != .minimal {
            let loaded = shownLogo == logo || session.artwork.cachedImage(logo, width: Int(640 * scale)) != nil
            ZStack(alignment: .bottomLeading) {
                if !loaded { name }
                ArtworkView(ref: logo, pixelWidth: Int(640 * scale), contentMode: .fit, label: item.name) {
                    shownLogo = logo
                    ArtworkClock.shared?.detailsShown("logo")
                }
                .frame(maxWidth: 640, maxHeight: 200, alignment: .bottomLeading)
                .accessibilityIdentifier("details.title")
            }
        } else {
            name
        }
    }

    private var name: some View {
        Text(item.name)
            .font(.system(size: 76, weight: .bold))
            .lineLimit(2)
            .frame(maxWidth: 1300, alignment: .leading)
            .accessibilityIdentifier("details.title")
    }

    /// Year, the ratings Jellyfin has, runtime, then the official rating and the file's
    /// format as badges. The badges arrive after the page opens, on the same line, so nothing moves.
    private var facts: some View {
        var parts: [String] = []
        if let year = item.year { parts.append(String(year)) }
        if let rating = item.communityRating { parts.append(String(format: "★ %.1f", rating)) }
        if let critics = item.criticRating { parts.append("\(Int(critics))% critics") }
        if item.kind == .series, !seasons.isEmpty {
            parts.append(seasons.count == 1 ? "1 season" : "\(seasons.count) seasons")
        } else if let runtime = item.runtime {
            parts.append(Format.runtime(runtime))
        }
        return HStack(spacing: 18) {
            Text(parts.joined(separator: "  ·  "))
            if let official = item.officialRating {
                FactBadge(text: official)
            }
            ForEach(mediaID.flatMap { session.extras.formats[$0] }?.badges ?? [], id: \.self) { badge in
                FactBadge(text: badge).accessibilityIdentifier("details.badge.\(badge)")
            }
        }
        .font(.system(size: 26, weight: .medium))
        .foregroundStyle(theme.secondaryText)
    }

    private var actions: some View {
        HStack(spacing: 22) {
            if let target {
                Button { session.playback.play(item: target) } label: {
                    Label(playTitle(target), systemImage: "play.fill")
                }
                .buttonStyle(CompactButtonStyle(prominent: true))
                .accessibilityIdentifier("details.play")
                if target.userData.isInProgress {
                    Button { session.playback.play(item: target, fromStart: true) } label: {
                        Label("Start Over", systemImage: "arrow.counterclockwise")
                    }
                    .accessibilityIdentifier("details.startOver")
                }
            }
            if item.kind != .episode {
                TrailerButton(trailers: session.extras.trailers[item.id], id: "details.trailer", playFile: playTrailer)
            }
            Button {
                if item.kind == .series { confirmingShow = true } else { setPlayed(!item.userData.played, item) }
            } label: {
                if item.userData.played {
                    Label("Mark Unwatched", systemImage: "eye.slash")
                } else {
                    Label("Mark Watched", systemImage: "checkmark")
                }
            }
            .accessibilityIdentifier("details.watched")
        }
        .buttonStyle(CompactButtonStyle())
        .focusSection()
        .confirmationDialog(
            item.userData.played ? "Mark all of \(item.name) as unwatched?" : "Mark all of \(item.name) as watched?",
            isPresented: $confirmingShow, titleVisibility: .visible
        ) {
            Button(item.userData.played ? "Mark Every Episode Unwatched" : "Mark Every Episode Watched") {
                setPlayed(!item.userData.played, item)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(item.userData.played
                 ? "Every episode in every season loses its watched mark and resume point."
                 : "Every episode in every season is marked watched, and resume points are cleared.")
        }
    }

    private func playTitle(_ target: MediaItem) -> String {
        let episode = item.kind == .series ? target.episodeLabel.map { " \($0)" } ?? "" : ""
        guard target.userData.isInProgress else { return "Play\(episode)" }
        return "Resume\(episode) \(Format.timestamp(target.userData.position))"
    }

    /// The server's first trailer file, from its start, in the app's player.
    private func playTrailer() {
        let (server, id, name) = (session.server, item.id, "\(item.name) · Trailer")
        session.playback.play(.init(id: "trailer-\(id)", name: name)) {
            guard let trailer = try await server.localTrailers(of: id).first else { throw TrailerGone() }
            var source = try await server.playbackSource(for: trailer)
            source.title = name
            source.startPosition = 0
            return (source, nil)
        }
    }

    private struct TrailerGone: LocalizedError {
        var errorDescription: String? { "The server no longer has this trailer." }
    }

    /// Marks this title, or one of its seasons, watched or unwatched; the page shows it at once.
    private func setPlayed(_ played: Bool, _ target: MediaItem) {
        Task {
            do {
                try await session.setPlayed(played, target)
                failure = nil
            } catch {
                failure = Format.error(error)
            }
        }
    }

    @ViewBuilder
    private var backdrop: some View {
        switch look.details {
        case .backdrop: fullBleedBackdrop
        case .poster:
            BlurredArtwork(ref: item.backdropRef ?? item.landscapeRef)
                .overlay(theme.background.opacity(0.6))
                .background(theme.background)
                .ignoresSafeArea()
        case .minimal: theme.background.ignoresSafeArea()
        }
    }

    private var fullBleedBackdrop: some View {
        ArtworkView(ref: item.backdropRef ?? item.landscapeRef, pixelWidth: Int(1920 * scale)) { ArtworkClock.shared?.detailsShown("backdrop") }
            .overlay {
                LinearGradient(
                    stops: [.init(color: theme.background.opacity(0.2), location: 0), .init(color: theme.background.opacity(0.97), location: 0.85)],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .overlay {
                LinearGradient(colors: [theme.background.opacity(0.8), .clear], startPoint: .leading, endPoint: .center)
            }
            .ignoresSafeArea()
    }
}

/// Season tabs over that season's episodes. Moving focus onto a tab switches season; a long
/// press on a tab marks the whole season watched or unwatched.
private struct SeasonsSection: View {
    let seasons: [MediaItem]
    let episodesBySeason: [ItemID: [MediaItem]]
    let togglePlayed: (MediaItem) -> Void
    @State private var selected: ItemID?
    @Environment(\.theme) private var theme

    init(seasons: [MediaItem], episodesBySeason: [ItemID: [MediaItem]], initial: ItemID?, togglePlayed: @escaping (MediaItem) -> Void) {
        self.seasons = seasons
        self.episodesBySeason = episodesBySeason
        self.togglePlayed = togglePlayed
        _selected = State(initialValue: initial ?? seasons.first?.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SeasonTabs(seasons: seasons.map { ($0.id, $0.name) }, selected: $selected) { id in
                if let season = seasons.first(where: { $0.id == id }) {
                    Button(season.userData.played ? "Mark Season Unwatched" : "Mark Season Watched") { togglePlayed(season) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("details.seasons")
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: theme.cardSpacing) {
                    ForEach(selected.flatMap { episodesBySeason[$0] } ?? []) { episode in
                        EpisodeCard(episode: episode)
                    }
                }
                .padding(.vertical, 28)
            }
            .scrollClipDisabled()
            .focusSection()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("details.episodes")
    }
}
