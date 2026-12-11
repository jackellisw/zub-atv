import SwiftUI
import ZenCache
import ZenCore
import ZenLook

/// A movie, show or episode, laid out like Infuse's page: the title over a big Play and round
/// buttons on the left, what Play starts on the right, over the look's details variant
/// (full-bleed backdrop, poster beside a blurred backdrop, or plain). A show adds its seasons and
/// episodes below and opens at one of its episodes (`DetailsRoute`). More Like This and Cast &
/// Crew come last, fetched as the page opens and kept for the session (`DetailsExtras`); the
/// file's format badges join the facts line once they arrive.
struct DetailsView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look
    @Environment(\.displayScale) private var scale
    @State private var item: MediaItem
    /// The show's episode the page is on; nil for a movie, or for a show's next episode.
    @State private var selected: ItemID?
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
    /// The facts, rating sources and footer Settings has turned on.
    @AppStorage(DetailsFields.key) private var fields = DetailsFields()
    /// Where the page's theme song is looked for.
    @State private var themeSources: [ThemeSource] = []

    init(item: MediaItem, store: LibraryStore) {
        let route = DetailsRoute(opening: item, store: store)
        let item = route.title
        _item = State(initialValue: item)
        _selected = State(initialValue: route.episode)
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

    /// What Play starts: the item itself, or a show's selected episode, else its next one.
    private var target: MediaItem? {
        guard item.kind == .series else { return item }
        return episodes.first { $0.id == selected } ?? nextEpisode
    }

    /// Format badges describe the file Play starts: a show's selected episode, else its first.
    private var mediaID: ItemID? {
        item.kind == .series ? (target ?? episodes.first)?.id : item.id
    }

    private var extrasKey: [ItemID?] { [item.id, mediaID] }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 40) {
                // The first row peeks in below, as on Infuse's page.
                hero
                    .containerRelativeFrame(.vertical, alignment: .bottomLeading) { height, _ in height * 0.62 }
                if !seasons.isEmpty {
                    SeasonsSection(seasons: seasons, episodesBySeason: episodesBySeason, selected: target?.id) { selected = $0 } togglePlayed: { season in
                        setPlayed(!season.userData.played, season)
                    }
                }
                moreLikeThis
                castAndCrew
                if fields.shows(.file), let format = mediaID.flatMap({ session.extras.formats[$0] }) {
                    FileFooter(server: session.account.serverName, format: format)
                }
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
            async let ratings: Void = extras.loadRatings(for: item, from: session.seerr)
            _ = await (details, similar, ratings)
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

    /// Infuse's layout: the title over Play and the round buttons on the left, and on the right
    /// what Play starts, an episode's heading over its facts, overview and ratings. The poster look
    /// puts the poster first.
    private var hero: some View {
        HStack(alignment: .bottom, spacing: 64) {
            if look.details == .poster {
                ArtworkView(ref: item.posterRef, pixelWidth: Int(300 * scale))
                    .frame(width: 300, height: 450)
                    .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius + 4, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
            }
            VStack(alignment: .leading, spacing: 34) {
                title
                actions
            }
            .frame(width: DetailsButtonStyle.pillWidth, alignment: .leading)
            about
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, 20)
    }

    /// What the right-hand side describes: a show's selected episode, else the title itself.
    private var subject: MediaItem { item.kind == .series ? target ?? item : item }

    private var about: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let heading = subject.episodeHeading {
                Text(heading)
                    .font(.system(size: 38, weight: .bold))
                    .lineLimit(1)
                    .accessibilityIdentifier("details.heading")
            }
            facts
            if let overview = subject.overview ?? item.overview, !overview.isEmpty {
                Text(overview)
                    .font(.system(size: 27))
                    .foregroundStyle(theme.text.opacity(0.9))
                    .lineLimit(3)
                    .frame(maxWidth: 1100, alignment: .leading)
            }
            titleFacts
            ratings
            if let failure {
                Text(failure).foregroundStyle(theme.warning)
            }
        }
    }

    /// The logo when there is one, with the name in its place until it loads.
    @ViewBuilder
    private var title: some View {
        if let logo = item.logoRef, look.details != .minimal {
            let width = Int(DetailsButtonStyle.pillWidth * scale)
            let loaded = shownLogo == logo || session.artwork.cachedImage(logo, width: width) != nil
            ZStack(alignment: .bottomLeading) {
                if !loaded { name }
                ArtworkView(ref: logo, pixelWidth: width, contentMode: .fit, label: item.name) {
                    shownLogo = logo
                    ArtworkClock.shared?.detailsShown("logo")
                }
                .frame(maxWidth: DetailsButtonStyle.pillWidth, maxHeight: 200, alignment: .bottomLeading)
                .accessibilityIdentifier("details.title")
            }
        } else {
            name
        }
    }

    private var name: some View {
        Text(item.name)
            .font(.system(size: 64, weight: .bold))
            .lineLimit(3)
            .minimumScaleFactor(0.6)
            .accessibilityIdentifier("details.title")
    }

    /// Runtime, release or air date, then the official rating and the file's format as badges, then
    /// genres. The badges arrive after the page opens, on the same line, so nothing moves.
    private var facts: some View {
        let subject = subject
        var parts: [String] = []
        if subject.kind == .series, !seasons.isEmpty {
            parts.append(seasons.count == 1 ? "1 season" : "\(seasons.count) seasons")
        } else if let runtime = subject.runtime, runtime >= 60 {
            parts.append(Format.runtime(runtime))
        }
        if subject.kind == .episode, let aired = subject.premiereDate {
            parts.append(aired.formatted(.dateTime.day().month(.abbreviated).year()))
        } else if let year = subject.year {
            parts.append(String(year))
        }
        return HStack(spacing: 26) {
            ForEach(parts, id: \.self) { Text($0) }
            if let official = subject.officialRating ?? item.officialRating {
                FactBadge(text: official)
            }
            ForEach(mediaID.flatMap { session.extras.formats[$0] }?.badges ?? [], id: \.self) { badge in
                FactBadge(text: badge).accessibilityIdentifier("details.badge.\(badge)")
            }
            if !item.genres.isEmpty {
                Text(item.genres.prefix(2).joined(separator: ", "))
            }
        }
        .font(.system(size: 26, weight: .medium))
        .foregroundStyle(theme.secondaryText)
        .lineLimit(1)
    }

    /// Director, writers, studio and the rest, as Settings allows, three to a line.
    @ViewBuilder
    private var titleFacts: some View {
        let people = session.extras.people[item.id] ?? []
        let facts = session.extras.facts[item.id] ?? TitleFacts()
        let entries = DetailsFact.allCases.filter { fields.shows(.fact($0)) }.compactMap { fact in
            fact.entry(item, people: people, facts: facts).map { (fact, $0.label, $0.value) }
        }
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(stride(from: 0, to: entries.count, by: 3)), id: \.self) { start in
                    HStack(spacing: 40) {
                        ForEach(entries[start..<min(start + 3, entries.count)], id: \.0) { fact, label, value in
                            HStack(spacing: 10) {
                                Text(label).foregroundStyle(theme.secondaryText)
                                Text(value).foregroundStyle(theme.text)
                            }
                            .lineLimit(1)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("details.fact.\(fact.rawValue)")
                        }
                    }
                }
            }
            .font(.system(size: 24, weight: .medium))
        }
    }

    /// Each source's score that Settings allows: the server's, and Seerr's when it is signed in.
    @ViewBuilder
    private var ratings: some View {
        let external = session.extras.ratings[item.id]
        let scores = RatingSource.allCases.filter { fields.shows(.rating($0)) }.compactMap { source in
            source.score(item, external).map { (source, $0) }
        }
        if !scores.isEmpty {
            HStack(spacing: 34) {
                ForEach(scores, id: \.0) { source, score in
                    HStack(spacing: 10) {
                        RatingBadge(source: source)
                        Text(score)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("details.rating.\(source.rawValue)")
                }
            }
            .font(.system(size: 26, weight: .semibold))
            .foregroundStyle(theme.text)
        }
    }

    /// Play over a row of round buttons.
    private var actions: some View {
        VStack(alignment: .leading, spacing: 30) {
            if let target {
                Button { session.playback.play(item: target) } label: {
                    Text(playTitle(target, naming: false))
                }
                .buttonStyle(DetailsButtonStyle(shape: .pill))
                .accessibilityLabel(playTitle(target, naming: true))
                .accessibilityIdentifier("details.play")
            }
            HStack(spacing: 24) {
                watchedButton
                if let target, target.userData.isInProgress {
                    Button { session.playback.play(item: target, fromStart: true) } label: {
                        Label("Start Over", systemImage: "arrow.counterclockwise")
                    }
                    .accessibilityIdentifier("details.startOver")
                }
                if item.kind != .episode {
                    TrailerButton(trailers: session.extras.trailers[item.id], id: "details.trailer", playFile: playTrailer)
                }
            }
            .buttonStyle(DetailsButtonStyle())
        }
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

    /// Marks the movie, or asks before marking every episode of the show. An episode is marked
    /// from its card's long-press menu.
    private var watchedButton: some View {
        Button {
            if item.kind == .series { confirmingShow = true } else { setPlayed(!item.userData.played, item) }
        } label: {
            if item.userData.played {
                Label("Mark Unwatched", systemImage: "eye.slash")
            } else {
                Label("Mark Watched", systemImage: "eye")
            }
        }
        .accessibilityIdentifier("details.watched")
    }

    /// "Play", or "Resume 12:34"; `naming` adds a show's episode, "Play S1 E2", for VoiceOver.
    private func playTitle(_ target: MediaItem, naming: Bool) -> String {
        let episode = naming && item.kind == .series ? target.episodeLabel.map { " \($0)" } ?? "" : ""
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
                .overlay(theme.background.opacity(0.45))
                .background(theme.background)
                .ignoresSafeArea()
        case .minimal: theme.background.ignoresSafeArea()
        }
    }

    /// The artwork at full strength across the top, where no text sits: the fade starts at the
    /// title, darkest under the rows and down the left, and nothing dims the whole picture.
    private var fullBleedBackdrop: some View {
        ArtworkView(ref: item.backdropRef ?? item.landscapeRef, pixelWidth: Int(1920 * scale)) { ArtworkClock.shared?.detailsShown("backdrop") }
            .overlay {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.15),
                        .init(color: theme.background.opacity(0.55), location: 0.4),
                        .init(color: theme.background.opacity(0.88), location: 0.62),
                        .init(color: theme.background.opacity(0.97), location: 0.85),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .overlay {
                LinearGradient(
                    stops: [.init(color: theme.background.opacity(0.6), location: 0), .init(color: .clear, location: 0.5)],
                    startPoint: .leading, endPoint: .trailing
                )
            }
            .ignoresSafeArea()
    }
}

/// What a details page opens on: a movie or show, and for a show the episode it is on. An
/// episode opens as its show at that episode, so the viewer can move to another episode or
/// season from there; one whose show is not in the library opens on its own.
struct DetailsRoute {
    var title: MediaItem
    var episode: ItemID?

    init(opening item: MediaItem, store: LibraryStore) {
        if let series = item.episode?.seriesID, let show = try? store.fetch(.item(series)) {
            title = show
            episode = item.id
        } else {
            title = item
        }
    }
}

/// Season tabs over that season's episodes, opening at the selected episode's season with that
/// episode in view and marked. Focus coming into the episodes lands on it, and focus moving
/// along them selects each, so the page above describes the episode under focus. Moving focus onto a
/// tab switches season; a long press on a tab marks the whole season watched or unwatched.
private struct SeasonsSection: View {
    let seasons: [MediaItem]
    let episodesBySeason: [ItemID: [MediaItem]]
    /// The episode the page is on.
    let selected: ItemID?
    /// Focus on an episode selects it.
    let select: (ItemID) -> Void
    let togglePlayed: (MediaItem) -> Void
    @State private var season: ItemID?
    @FocusState private var focused: ItemID?
    @Environment(\.theme) private var theme

    init(seasons: [MediaItem], episodesBySeason: [ItemID: [MediaItem]], selected: ItemID?, select: @escaping (ItemID) -> Void, togglePlayed: @escaping (MediaItem) -> Void) {
        self.seasons = seasons
        self.episodesBySeason = episodesBySeason
        self.selected = selected
        self.select = select
        self.togglePlayed = togglePlayed
        let initial = selected.flatMap { selected in
            episodesBySeason.first { $0.value.contains { $0.id == selected } }?.key
        }
        _season = State(initialValue: initial ?? seasons.first?.id)
    }

    var body: some View {
        let shown = season.flatMap { episodesBySeason[$0] } ?? []
        VStack(alignment: .leading, spacing: 12) {
            SeasonTabs(seasons: seasons.map { ($0.id, $0.name) }, selected: $season) { id in
                if let season = seasons.first(where: { $0.id == id }) {
                    Button(season.userData.played ? "Mark Season Unwatched" : "Mark Season Watched") { togglePlayed(season) }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("details.seasons")
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: theme.cardSpacing) {
                        ForEach(shown) { episode in
                            EpisodeCard(episode: episode, isSelected: episode.id == selected)
                                .focused($focused, equals: episode.id)
                                .id(episode.id)
                        }
                    }
                    .padding(.vertical, 28)
                }
                .scrollClipDisabled()
                .onAppear { if let selected { scroller.scrollTo(selected, anchor: .leading) } }
            }
            .focusSection()
            // As with the season tabs, focus enters on the nearest card, then moves on to the selected one.
            .onChange(of: focused) { old, new in
                guard let new else { return }
                if old == nil, let selected, new != selected, shown.contains(where: { $0.id == selected }) { focused = selected } else { select(new) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("details.episodes")
    }
}

private extension MediaItem {
    /// Infuse's heading for an episode: "S9 • E1 - Title"; nil for anything else.
    var episodeHeading: String? {
        guard let episode else { return nil }
        let number = [episode.season.map { "S\($0)" }, episode.number.map { "E\($0)" }].compactMap { $0 }.joined(separator: " • ")
        return number.isEmpty ? name : "\(number) - \(name)"
    }
}
