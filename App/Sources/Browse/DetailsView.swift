import SwiftUI
import ZenCache
import ZenCore
import ZenLook

/// How far down a details page the viewer has gone, from where focus is. It sets where the page
/// scrolls and how the backdrop reads behind it.
enum DetailsStage: Hashable {
    /// The buttons: the backdrop and the lockup at its bottom left, nothing else.
    case hero
    /// A show's seasons and episodes: the lockup lifts to sit above them and describes the
    /// episode under focus, over the backdrop shaded on the left.
    case episodes
    /// Cast & Crew and everything after, scrolled up to the top of the screen, over the backdrop
    /// blurred and dimmed.
    case below
}

/// A movie, show or episode. At first only the backdrop shows, with the title, one line of facts,
/// the overview and the buttons at its bottom left; Down brings up a show's seasons and episodes,
/// then Cast & Crew, More Like This and About (`DetailsStage`). The look's details variant sets
/// what is behind (full-bleed backdrop, poster over a blurred backdrop, or plain). A show opens
/// at one of its episodes (`DetailsRoute`). The extras are fetched as the page opens and kept
/// for the session (`DetailsExtras`); the file's format badges join the facts line once they arrive.
struct DetailsView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look
    @Environment(\.displayScale) private var scale
    @Environment(\.isEnabled) private var isEnabled
    @State private var item: MediaItem
    /// The show's episode the page is on; nil for a movie, or for a show's next episode.
    @State private var selected: ItemID?
    @State private var seasons: [MediaItem]
    @State private var episodes: [MediaItem]
    @State private var episodesByID: [ItemID: MediaItem]
    @State private var nextEpisode: MediaItem?
    @State private var episodesBySeason: [ItemID: [MediaItem]]
    private let initialRevision: UInt64
    @State private var failure: String?
    /// The logo that has loaded; until then the title is text.
    @State private var shownLogo: ImageRef?
    /// The first fetch of the page's extras has finished, so empty rows are really empty.
    @State private var extrasSettled = false
    /// The stage focus was last in; it stays put while focus is nowhere, as under a menu.
    @State private var stage = DetailsStage.hero
    @FocusState private var focusedStage: DetailsStage?
    @FocusState private var playFocused: Bool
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
        _episodesByID = State(initialValue: Dictionary(uniqueKeysWithValues: initialEpisodes.map { ($0.id, $0) }))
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

    /// What Play starts: the item itself, or a show's selected episode, else its next one. O(1) lookup.
    private var target: MediaItem? {
        guard item.kind == .series else { return item }
        return selected.flatMap { episodesByID[$0] } ?? nextEpisode
    }

    /// What the lockup describes: a show's selected episode, else the title itself.
    private var subject: MediaItem { item.kind == .series ? target ?? item : item }

    /// Format badges describe the file Play starts: a show's selected episode, else its first.
    private var mediaID: ItemID? {
        item.kind == .series ? (target ?? episodes.first)?.id : item.id
    }

    private var extrasKey: [ItemID?] { [item.id, mediaID] }

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    hero
                        .containerRelativeFrame(.vertical, alignment: .bottomLeading)
                        .focused($focusedStage, equals: .hero)
                        .id(DetailsStage.hero)
                    Group {
                        if !seasons.isEmpty {
                            SeasonsSection(seasons: seasons, episodesBySeason: episodesBySeason, selected: target?.id) { selected = $0 } togglePlayed: { season in
                                setPlayed(!season.userData.played, season)
                            }
                            .focused($focusedStage, equals: .episodes)
                            // Scrolled to the bottom of the screen at `.episodes`: the lockup sits
                            // above the tabs, and the episodes are where the focus engine keeps a
                            // focused episode card, so moving down onto one scrolls nothing.
                            Color.clear.frame(height: 152).id(DetailsStage.episodes)
                        }
                        below
                            .focused($focusedStage, equals: .below)
                    }
                    // Back from anywhere below the buttons returns to them before it leaves.
                    .onExitCommand {
                        stage = .hero
                        playFocused = true
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollClipDisabled()
            // Edge to edge top to bottom, so the hero is the whole screen and nothing peeks under it.
            .ignoresSafeArea(.container, edges: .vertical)
            .onChange(of: focusedStage) { _, focused in
                if let focused { stage = focused }
            }
            // Only on entering a stage: moving along the tabs or episodes never scrolls the page.
            // A turn later than the focus change, after the focus engine has started its own
            // scroll to the newly focused view, so this one takes over from it.
            .onChange(of: stage) { _, stage in
                DispatchQueue.main.async {
                    withAnimation(.easeOut(duration: 0.35)) {
                        switch stage {
                        case .hero: scroller.scrollTo(DetailsStage.hero, anchor: .top)
                        case .episodes: scroller.scrollTo(DetailsStage.episodes, anchor: .bottom)
                        case .below: scroller.scrollTo(DetailsStage.below, anchor: .top)
                        }
                    }
                }
            }
        }
        .background { backdrop }
        .toolbar(.hidden, for: .tabBar)
        .onAppear { ArtworkClock.shared?.detailsAppeared() }
        .themeSong(isEnabled ? themeSources : [])
        .task(id: item.id) {
            guard isEnabled else { return }
            themeSources = await session.themeSources(for: item)
        }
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
                        episodesByID = Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0) })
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
            guard isEnabled else { return }
            // Debounce when scrubbing across episodes so scrolling 15 episodes fires 1 request instead of 15.
            if extrasSettled {
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
            }
            let extras = session.extras
            async let details: Void = extras.loadDetails(item: item.id, media: mediaID)
            async let similar: Void = hasSimilar ? extras.loadSimilar(to: item.id) : ()
            async let ratings: Void = extras.loadRatings(for: item, from: session.seerr)
            _ = await (details, similar, ratings)
            extrasSettled = true
        }
        .task(id: target?.id) {
            guard isEnabled, let target else { return }
            if extrasSettled {
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
            }
            session.playback.prefetch(item: target)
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

    /// The lockup at the bottom left, 80 points up from the edge; the poster look adds the
    /// poster at the bottom right.
    private var hero: some View {
        HStack(alignment: .bottom, spacing: 64) {
            lockup
            Spacer(minLength: 0)
            if look.details == .poster {
                ArtworkView(ref: item.posterRef, pixelWidth: Int(260 * scale))
                    .frame(width: 260, height: 390)
                    .clipShape(RoundedRectangle(cornerRadius: theme.cornerRadius + 4, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 16, y: 10)
            }
        }
        .padding(.bottom, 80)
    }

    /// The title, then what Play starts (a show's episode heading, its facts and overview, which
    /// follow focus along the episodes), then the buttons.
    private var lockup: some View {
        VStack(alignment: .leading, spacing: 0) {
            title
                .padding(.bottom, item.kind == .series ? 18 : 20)
            VStack(alignment: .leading, spacing: 0) {
                if let heading = subject.episodeHeading {
                    Text(heading)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(theme.text.opacity(0.96))
                        .lineLimit(1)
                        .accessibilityIdentifier("details.heading")
                        .padding(.bottom, 10)
                }
                facts
                if let overview = heroOverview {
                    overviewText(overview)
                        .padding(.top, 14)
                }
            }
            .animation(.easeOut(duration: 0.15), value: target?.id)
            if let failure {
                Text(failure)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(theme.warning)
                    .padding(.top, 14)
            }
            actions
                .padding(.top, 28)
        }
    }

    /// The logo when there is one, with the name in its place until it loads.
    @ViewBuilder
    private var title: some View {
        if let logo = item.logoRef, look.details != .minimal {
            let width = Int(520 * scale)
            let loaded = shownLogo == logo || session.artwork.cachedImage(logo, width: width) != nil
            ZStack(alignment: .bottomLeading) {
                if !loaded { name }
                ArtworkView(ref: logo, pixelWidth: width, contentMode: .fit, label: item.name) {
                    shownLogo = logo
                    ArtworkClock.shared?.detailsShown("logo")
                }
                .frame(maxWidth: 520, maxHeight: 140, alignment: .bottomLeading)
                .accessibilityIdentifier("details.title")
            }
        } else {
            name
        }
    }

    private var name: some View {
        Text(item.name)
            .font(.system(size: 60, weight: .bold))
            .tracking(-0.5)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .foregroundStyle(theme.text)
            .accessibilityIdentifier("details.title")
            .frame(maxWidth: 840, alignment: .leading)
    }

    /// One line: a movie's year and runtime, an episode's runtime and air date, a show's seasons,
    /// with the first genre; then the official rating and the file's standout formats as badges,
    /// which arrive after the page opens on the same line, so nothing moves; then the first three
    /// scores. About has the rest.
    private var facts: some View {
        let subject = subject
        var parts: [String] = []
        let runtime = subject.runtime.flatMap { $0 >= 60 ? Format.runtime($0) : nil }
        if subject.kind == .series, !seasons.isEmpty {
            parts.append(seasons.count == 1 ? "1 season" : "\(seasons.count) seasons")
            parts += subject.year.map { [String($0)] } ?? []
        } else if subject.kind == .episode {
            parts += [runtime, subject.premiereDate?.formatted(.dateTime.day().month(.abbreviated).year())].compactMap { $0 }
        } else {
            parts += [subject.year.map(String.init), runtime].compactMap { $0 }
        }
        if let genre = item.genres.first { parts.append(genre) }
        return HStack(spacing: 14) {
            if !parts.isEmpty { Text(parts.joined(separator: " · ")) }
            if let official = subject.officialRating ?? item.officialRating {
                FactBadge(text: official)
            }
            ForEach(mediaID.flatMap { session.extras.formats[$0] }?.highlights ?? [], id: \.self) { badge in
                FactBadge(text: badge).accessibilityIdentifier("details.badge.\(badge)")
            }
            HStack(spacing: 18) {
                ForEach(scores.prefix(3), id: \.source) { score in
                    RatingScore(source: score.source, score: score.score)
                        .accessibilityIdentifier("details.rating.\(score.source.rawValue)")
                }
            }
            .padding(.leading, 6)
        }
        .font(.system(size: 24, weight: .medium))
        .foregroundStyle(theme.text.opacity(0.74))
        .lineLimit(1)
        .frame(maxWidth: 960, alignment: .leading)
    }

    /// The selected episode's overview, else the title's.
    private var heroOverview: String? {
        let overview = subject.overview ?? item.overview
        return overview?.isEmpty == false ? overview : nil
    }

    /// Two lines at most; a show keeps room for both, so the lockup holds still as focus moves
    /// along its episodes. Avoids a `GeometryReader` + hidden duplicate `Text` double-layout pass.
    private func overviewText(_ overview: String) -> some View {
        Text(overview)
            .font(.system(size: 25))
            .lineSpacing(4)
            .foregroundStyle(theme.text.opacity(0.84))
            .lineLimit(2, reservesSpace: item.kind == .series)
            .frame(maxWidth: 840, alignment: .leading)
    }

    private func isOverviewLikelyTruncated(_ overview: String) -> Bool {
        overview.count > 130 || overview.contains("\n")
    }

    /// Each source's score that Settings allows: the server's, and Seerr's when it is signed in.
    private var scores: [(source: RatingSource, score: String)] {
        let external = session.extras.ratings[item.id]
        return RatingSource.allCases.filter { fields.shows(.rating($0)) }.compactMap { source in
            source.score(item, external).map { (source, $0) }
        }
    }

    /// Play, then Start Over while what Play starts is part watched, Watched and Trailer.
    private var actions: some View {
        HStack(spacing: 18) {
            if let target {
                Button { session.playback.play(item: target) } label: {
                    Label(playTitle(target), systemImage: "play.fill")
                }
                .buttonStyle(DetailsButtonStyle(shape: .pill))
                .focused($playFocused)
                .accessibilityIdentifier("details.play")
                if target.userData.isInProgress {
                    Button { session.playback.play(item: target, fromStart: true) } label: {
                        Label("Start Over", systemImage: "arrow.counterclockwise")
                    }
                    .accessibilityIdentifier("details.startOver")
                }
            }
            watchedButton
            if item.kind != .episode {
                TrailerButton(trailers: session.extras.trailers[item.id], id: "details.trailer", playFile: playTrailer)
            }
        }
        .buttonStyle(DetailsButtonStyle())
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

    /// "Play", "Play S2 E1", "Resume · 23 min left", "Resume S2 E1 · 23 min".
    private func playTitle(_ target: MediaItem) -> String {
        let episode = item.kind == .series ? target.episodeLabel.map { " \($0)" } ?? "" : ""
        guard target.userData.isInProgress else { return "Play\(episode)" }
        guard let runtime = target.runtime, runtime - target.userData.position >= 60 else { return "Resume\(episode)" }
        let left = Format.runtime(runtime - target.userData.position)
        return episode.isEmpty ? "Resume · \(left) left" : "Resume\(episode) · \(left)"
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

    // MARK: Below

    /// Movies and shows have look-alikes; an episode's would be other shows' episodes.
    private var hasSimilar: Bool { item.kind != .episode }

    /// Cast & Crew, More Like This, then About and the file. At `.below` the page scrolls the top
    /// of this to the top of the screen, so the rows start inside its 60-point safe margin.
    private var below: some View {
        VStack(alignment: .leading, spacing: 52) {
            castAndCrew
            moreLikeThis
            about
        }
        .padding(.top, 60)
        .id(DetailsStage.below)
        .padding(.bottom, 72)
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

    /// The title's overview when the hero gave another or cut it short, every genre, the facts and
    /// scores Settings allows, and the file Play starts.
    @ViewBuilder
    private var about: some View {
        let people = session.extras.people[item.id] ?? []
        let titleFacts = session.extras.facts[item.id] ?? TitleFacts()
        let genres: [DetailsAbout.Fact] = item.genres.isEmpty ? [] : [("genres", item.genres.count == 1 ? "Genre" : "Genres", item.genres.joined(separator: ", "))]
        let facts = genres + DetailsFact.allCases.filter { fields.shows(.fact($0)) }.compactMap { fact in
            fact.entry(item, people: people, facts: titleFacts).map { (fact.rawValue, $0.label, $0.value) }
        }
        let overview = item.overview.flatMap { $0.isEmpty || ($0 == heroOverview && !isOverviewLikelyTruncated($0)) ? nil : $0 }
        let format = fields.shows(.file) ? mediaID.flatMap { session.extras.formats[$0] } : nil
        let currentScores = scores
        if overview != nil || !facts.isEmpty || !currentScores.isEmpty || format != nil {
            DetailsAbout(overview: overview, facts: facts, scores: currentScores,
                         file: format.map { FileFooter(server: session.account.serverName, format: $0) })
        }
    }

    // MARK: Backdrop

    /// The look's artwork with the stage's shading: at `.hero` only under the lockup, at the
    /// bottom left, with the top half and the right untouched; at `.episodes` down the left and
    /// along the bottom, behind the lifted lockup and the episodes; at `.below`, blurred and dimmed.
    private var backdrop: some View {
        let ref = item.backdropRef ?? item.landscapeRef
        return ZStack {
            switch look.details {
            case .backdrop:
                ArtworkView(ref: ref, pixelWidth: Int(1920 * scale)) { ArtworkClock.shared?.detailsShown("backdrop") }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            case .poster:
                BlurredArtwork(ref: ref).overlay(theme.background.opacity(stage == .below ? 0.84 : 0.45))
                    .animation(.easeOut(duration: 0.35), value: stage == .below)
            case .minimal:
                EmptyView()
            }
            LinearGradient(stops: [
                .init(color: .clear, location: 0.50),
                .init(color: theme.background.opacity(0.32), location: 0.68),
                .init(color: theme.background.opacity(0.75), location: 0.86),
                .init(color: theme.background.opacity(0.92), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [
                .init(color: theme.background.opacity(0.55), location: 0),
                .init(color: theme.background.opacity(0.24), location: 0.38),
                .init(color: .clear, location: 0.72),
            ], startPoint: .bottomLeading, endPoint: .topTrailing)
            if stage == .episodes {
                ZStack {
                    LinearGradient(stops: [
                        .init(color: theme.background.opacity(0.68), location: 0),
                        .init(color: theme.background.opacity(0.54), location: 0.5),
                        .init(color: theme.background.opacity(0.20), location: 0.8),
                        .init(color: theme.background.opacity(0.14), location: 1),
                    ], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0.55),
                        .init(color: theme.background.opacity(0.85), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                }
                .transition(.opacity)
            }
            // Only mount the blurred layer in `.backdrop` mode once the viewer scrolls below,
            // avoiding duplicate `BlurredArtwork` in `.poster` mode and idle GPU texture retention at `.hero`.
            if look.details == .backdrop, stage == .below {
                BlurredArtwork(ref: ref)
                    .overlay(theme.background.opacity(0.84))
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.3), value: stage)
        .background(theme.background)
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
/// along them selects each, so the lockup above describes the episode under focus. Moving focus onto a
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
        VStack(alignment: .leading, spacing: 0) {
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
    /// An episode's heading, "S2 · E1 — Chapter 2"; nil for anything else.
    var episodeHeading: String? {
        guard let episode else { return nil }
        let number = [episode.season.map { "S\($0)" }, episode.number.map { "E\($0)" }].compactMap { $0 }.joined(separator: " · ")
        return number.isEmpty ? name : "\(number) — \(name)"
    }
}
