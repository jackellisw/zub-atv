import AddonKit
import SeerrKit
import SwiftUI
import ZenCore
import ZenDiscover

/// Where a TMDB title opens: the server's own details page when the server has it (the
/// brief's rule: only the server copy), else the TMDB title page with addon streams.
struct TitleRoute: View {
    let title: DiscoverTitle
    @Environment(Session.self) private var session
    @State private var serverItem: MediaItem?
    @State private var resolvedID: ItemID?

    var body: some View {
        let onServerID = session.discover.onServer[title.tmdbKey]
        Group {
            if let serverItem, resolvedID == onServerID {
                DetailsView(item: serverItem, store: session.store)
            } else if onServerID == nil {
                TitleView(title: title, session: session)
            } else {
                Color.clear
            }
        }
        .task(id: onServerID) {
            guard let id = onServerID else {
                serverItem = nil
                resolvedID = nil
                return
            }
            if resolvedID == id, serverItem != nil { return }
            let store = session.store
            let fetched = await Task.detached(priority: .userInitiated) {
                try? store.fetch(.item(id))
            }.value
            guard !Task.isCancelled else { return }
            serverItem = fetched
            resolvedID = id
        }
    }
}

/// A title the server does not have, laid out like the details page: backdrop, title, facts,
/// scores, overview, then Play (when an addon has a stream), Sources and Request. A show adds a
/// season and episode picker for addon playback. Cast & Crew and TMDB's facts come last.
struct TitleView: View {
    @State private var model: TitleModel
    @FocusState private var focus: Control?
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var scale

    private enum Control: Hashable { case play, sources, request }

    init(title: DiscoverTitle, session: Session) {
        _model = State(initialValue: TitleModel(title: title, session: session))
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 40) {
                hero
                    .containerRelativeFrame(.vertical, alignment: .bottomLeading) { height, _ in
                        model.isShow ? height * 0.88 : height
                    }
                if model.isShow, !model.seasons.isEmpty {
                    EpisodePicker(model: model)
                }
                if let details = model.details {
                    if !details.credits.isEmpty {
                        CardRow(title: "Cast & Crew", id: "title.cast") {
                            ForEach(details.credits) { CreditCard(credit: $0) }
                        }
                        .focusSection()
                    }
                    TitleAbout(details: details)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background { backdrop }
        .toolbar(.hidden, for: .tabBar)
        .task { await model.load() }
        .onDisappear { model.cancelTasks() }
        .themeSong(model.isShow ? model.details?.tvdbID.map { [.plex(tvdbID: String($0))] } ?? [] : [])
        // The player's last save can land just before or just after it closes.
        .onChange(of: session.playback.request == nil) { _, closed in
            if closed { model.progressChanged() }
        }
        .onChange(of: session.playback.addonProgressSaves) {
            if session.playback.request == nil { model.progressChanged() }
        }
        .onChange(of: model.streams) { _, streams in
            // Play turns up after the addons answer; take focus to it unless the viewer moved on.
            if case .found(let found) = streams, !found.isEmpty, focus == nil || focus == .request { focus = .play }
        }
        .sheet(item: $model.requestFlow) { flow in
            RequestSheet(title: model.title.title, flow: flow) { model.request($0) }
        }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(model.title.title)
                .font(.system(size: 76, weight: .bold))
                .lineLimit(2)
                .frame(maxWidth: 1300, alignment: .leading)
                .accessibilityIdentifier("title.name")
            facts
            TitleScores(ratings: model.ratings, tmdb: model.details?.summary.rating ?? model.title.rating)
            if !model.title.overview.isEmpty {
                Text(model.title.overview)
                    .font(.system(size: 27))
                    .foregroundStyle(theme.text.opacity(0.85))
                    .lineLimit(3)
                    .frame(maxWidth: 1050, alignment: .leading)
            }
            actions.padding(.top, 12)
            status
        }
        .padding(.bottom, 20)
    }

    /// "2008  ·  [15]  ·  1 h 39 min  ·  Animation, Comedy": year, certificate, length, genres,
    /// and a show's seasons, as far as they are known.
    private var facts: some View {
        let details = model.details
        var parts: [String] = []
        if let year = model.title.year { parts.append(String(year)) }
        let certificate = details?.certificate(in: [session.discover.region, "GB", "US"])
        var after: [String] = []
        if let runtime = details?.runtime, runtime > 0 {
            after.append(Format.runtime(TimeInterval(runtime * 60)) + (model.isShow ? " episodes" : ""))
        }
        let genres = details?.genres.prefix(3).joined(separator: ", ")
        after.append(genres.flatMap { $0.isEmpty ? nil : $0 } ?? (model.isShow ? "TV Show" : "Movie"))
        if model.isShow, !model.seasons.isEmpty {
            after.append(model.seasons.count == 1 ? "1 season" : "\(model.seasons.count) seasons")
        }
        return HStack(spacing: 16) {
            if !parts.isEmpty { Text(parts.joined(separator: "  ·  ")) }
            if let certificate {
                FactBadge(text: certificate)
            }
            Text(after.joined(separator: "  ·  "))
        }
        .font(.system(size: 26, weight: .medium))
        .foregroundStyle(theme.secondaryText)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("title.facts")
    }

    private var actions: some View {
        HStack(spacing: 22) {
            if case .found(let streams) = model.streams, !streams.isEmpty {
                Button { model.play() } label: {
                    Label(playTitle, systemImage: "play.fill")
                }
                .buttonStyle(CompactButtonStyle(prominent: true))
                .focused($focus, equals: .play)
                .accessibilityIdentifier("title.play")
                NavigationLink {
                    SourcesView(title: model.playerTitle(model.episode), streams: streams) { model.play($0) }
                } label: {
                    Label("Sources", systemImage: "list.bullet")
                }
                .focused($focus, equals: .sources)
                .accessibilityIdentifier("title.sources")
            }
            // TMDB's trailers are web videos only; they open in the YouTube or Vimeo app.
            TrailerButton(trailers: model.details.map { Trailers(remote: $0.trailers) }, id: "title.trailer")
            if model.canRequest {
                Button { model.startRequest() } label: {
                    Label(model.isShow ? "Request…" : "Request", systemImage: "plus")
                }
                .disabled(model.requesting)
                .focused($focus, equals: .request)
                .accessibilityIdentifier("title.request")
            }
            if let badge = TitleBadge(model.availability) {
                BadgeView(badge: badge)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(badge.label)
                    .accessibilityIdentifier("title.badge")
            }
        }
        .buttonStyle(CompactButtonStyle())
        .focusSection()
    }

    private var playTitle: String {
        let episode = model.episode.map { " \($0.label)" } ?? ""
        guard model.resume > 0 else { return "Play\(episode)" }
        return "Resume\(episode) \(Format.timestamp(model.resume))"
    }

    @ViewBuilder
    private var status: some View {
        Group {
            if let failure = model.failure {
                Text(failure).foregroundStyle(theme.warning)
            } else if model.streams == .searching {
                HStack(spacing: 14) {
                    ProgressView()
                    Text("Finding streams…")
                }
            } else if let reason = model.unplayable?.errorDescription {
                Text(reason)
            }
        }
        .font(.system(size: 24))
        .foregroundStyle(theme.secondaryText)
    }

    private var backdrop: some View {
        // tvOS draws every TV 1920 points wide.
        RemoteImage(image: model.title.backdrop, pixelWidth: Int(1920 * scale))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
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

/// Season tabs over that season's episodes. Selecting an episode plays it from an addon.
private struct EpisodePicker: View {
    let model: TitleModel
    @State private var season: Int?

    var body: some View {
        let selected = season ?? model.episode?.season ?? model.seasons.first?.number
        VStack(alignment: .leading, spacing: 12) {
            SeasonTabs(seasons: model.seasons.map { ($0.number, $0.name) }, selected: Binding { selected } set: { season = $0 })
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 40) {
                    if let selected {
                        ForEach(model.episodes[selected] ?? []) { episode in
                            EpisodeTile(season: selected, episode: episode, model: model)
                        }
                    }
                }
                .padding(.vertical, 28)
            }
            .scrollClipDisabled()
            .focusSection()
        }
        .task(id: selected) {
            if let selected { await model.loadEpisodes(selected) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("title.episodes")
    }
}

private struct EpisodeTile: View {
    let season: Int
    let episode: EpisodeInfo
    let model: TitleModel
    var width: CGFloat = 400
    @Environment(\.displayScale) private var scale
    @Environment(\.theme) private var theme

    var body: some View {
        let ref = EpisodeRef(season: season, episode: episode.number)
        Button { model.play(episode: ref) } label: {
            let height = width * 9 / 16
            let lift = liftScale(CGSize(width: width, height: height))
            VStack(alignment: .leading, spacing: 14) {
                RemoteImage(image: episode.still, pixelWidth: Int((width * scale * lift).rounded(.up)), growth: lift)
                    .frame(width: width, height: height)
                    .overlay(alignment: .topTrailing) {
                        if ref == model.episode {
                            Image(systemName: "play.circle.fill").font(.system(size: 34)).padding(12)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .hoverEffect(.highlight)
                FocusedCaption(overhang: height * (lift - 1) / 2) {
                    Text("\(episode.number). \(episode.name)")
                        .font(.system(size: 24, weight: .medium))
                        .lineLimit(1)
                        .frame(width: width, alignment: .leading)
                }
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(episode.name)
    }
}

/// Every stream the addons returned, in their order: quality, addon, size, on one glass panel.
/// Picking one plays it; the list stays underneath, so another source is one press away if
/// that one fails.
struct SourcesView: View {
    let title: String
    let streams: [AddonStream]
    let play: (AddonStream) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 20) {
                Text(title).font(.title2.bold())
                Text(streams.count == 1 ? "1 source" : "\(streams.count) sources").foregroundStyle(theme.secondaryText)
                LazyVStack(spacing: 6) {
                    ForEach(Array(streams.enumerated()), id: \.offset) { _, stream in
                        Button { play(stream) } label: {
                            SourceRow(stream: stream)
                        }
                        .buttonStyle(SourceRowStyle())
                    }
                }
                .padding(SourceRowStyle.inset)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: SourceRowStyle.radius + SourceRowStyle.inset, style: .continuous))
            }
            .frame(maxWidth: 1500, alignment: .leading)
            .padding(.vertical, 40)
        }
        .toolbar(.hidden, for: .tabBar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sources.list")
    }
}

private struct SourceRow: View {
    let stream: AddonStream

    var body: some View {
        let quality = stream.quality.label
        let name = stream.name.map { $0.split(separator: "\n").joined(separator: " ") }
        VStack(alignment: .leading, spacing: 6) {
            Text(quality.isEmpty ? name ?? "Stream" : quality)
                .font(.system(size: 29, weight: .semibold))
            Text([stream.addonName, name].compactMap { $0 }.joined(separator: "  ·  "))
                .font(.system(size: 23, weight: .medium))
                .opacity(0.75)
            if let details = stream.filename ?? stream.details {
                Text(details.split(separator: "\n").joined(separator: "  "))
                    .font(.system(size: 21))
                    .opacity(0.6)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A row of a list on glass: plain at rest, the accent under focus.
struct SourceRowStyle: ButtonStyle {
    static let radius: CGFloat = 18
    /// Between a panel's edge and its rows, so their corners share a centre and a focused
    /// row's lift stays inside the panel.
    static let inset: CGFloat = 20

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused
        @Environment(\.theme) private var theme

        var body: some View {
            configuration.label
                .padding(.horizontal, 32)
                .padding(.vertical, 20)
                .foregroundStyle(isFocused ? theme.onAccent : theme.text)
                .controlFill(isFocused ? theme.focusFill : .none, in: RoundedRectangle(cornerRadius: SourceRowStyle.radius, style: .continuous))
                .scaleEffect(isFocused ? 1.02 : 1)
                .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}
