import AddonKit
import SeerrKit
import SwiftUI
import ZenDiscover

/// Where a TMDB title opens: the server's own details page when the server has it (the
/// brief's rule: only the server copy), else the TMDB title page with addon streams.
struct TitleRoute: View {
    let title: DiscoverTitle
    @Environment(Session.self) private var session

    var body: some View {
        if let id = session.discover.onServer[title.tmdbKey], let item = try? session.store.fetch(.item(id)) {
            DetailsView(item: item, store: session.store)
        } else {
            TitleView(title: title, session: session)
        }
    }
}

/// A title the server does not have, laid out like the details page: backdrop, title, year,
/// overview, then Play (when an addon has a stream), Sources and Request. A show adds a
/// season and episode picker for addon playback.
struct TitleView: View {
    @State private var model: TitleModel
    @State private var choosingSeasons = false
    @FocusState private var focus: Control?
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme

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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background { backdrop }
        .toolbar(.hidden, for: .tabBar)
        .task { await model.load() }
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
        .sheet(isPresented: $choosingSeasons) {
            SeasonRequestSheet(seasons: model.seasons) { model.requestShow(seasons: $0) }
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

    private var facts: some View {
        var parts: [String] = []
        if let year = model.title.year { parts.append(String(year)) }
        parts.append(model.isShow ? "TV Show" : "Movie")
        if model.isShow, !model.seasons.isEmpty {
            parts.append(model.seasons.count == 1 ? "1 season" : "\(model.seasons.count) seasons")
        }
        return Text(parts.joined(separator: "  ·  "))
            .font(.system(size: 26, weight: .medium))
            .foregroundStyle(theme.secondaryText)
    }

    private var actions: some View {
        HStack(spacing: 22) {
            if case .found(let streams) = model.streams, !streams.isEmpty {
                Button { model.play() } label: {
                    Label(playTitle, systemImage: "play.fill")
                }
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
            if model.canRequest {
                Button {
                    if model.isShow { choosingSeasons = true } else { model.requestMovie() }
                } label: {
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
            } else {
                switch model.streams {
                case .searching:
                    HStack(spacing: 14) {
                        ProgressView()
                        Text("Finding streams…")
                    }
                case .found(let streams) where streams.isEmpty:
                    Text("None of your addons has a stream for this.")
                case .unavailable where model.details != nil && !model.hasAddons:
                    Text("Add an addon in Settings to play titles your server doesn't have.")
                case .unavailable where model.details != nil:
                    Text("TMDB has no IMDb id for this, so addons can't look it up.")
                default:
                    EmptyView()
                }
            }
        }
        .font(.system(size: 24))
        .foregroundStyle(theme.secondaryText)
    }

    private var backdrop: some View {
        RemoteImage(url: model.title.backdrop?.url(.w1280), pixels: 1920)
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
    @FocusState private var focused: Int?

    var body: some View {
        let selected = season ?? model.episode?.season ?? model.seasons.first?.number
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                ForEach(model.seasons, id: \.number) { info in
                    Button(info.name) { season = info.number }
                        .buttonStyle(SeasonTab(isSelected: info.number == selected))
                        .focused($focused, equals: info.number)
                }
            }
            .focusSection()
            .onChange(of: focused) { _, number in
                if let number { season = number }
            }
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
            VStack(alignment: .leading, spacing: 14) {
                RemoteImage(url: episode.still?.url(.w500), pixels: Int(width * scale))
                    .frame(width: width, height: width * 9 / 16)
                    .overlay(alignment: .topTrailing) {
                        if ref == model.episode {
                            Image(systemName: "play.circle.fill").font(.system(size: 34)).padding(12)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .hoverEffect(.highlight)
                Text("\(episode.number). \(episode.name)")
                    .font(.system(size: 24, weight: .medium))
                    .lineLimit(1)
                    .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(episode.name)
    }
}

private struct SeasonTab: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, isSelected: isSelected)
    }

    private struct Styled: View {
        let configuration: Configuration
        let isSelected: Bool
        @Environment(\.isFocused) private var isFocused
        @Environment(\.theme) private var theme

        var body: some View {
            configuration.label
                .font(.system(size: 26, weight: .semibold))
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .foregroundStyle(isFocused ? theme.onAccent : isSelected ? theme.text : theme.secondaryText)
                .background(Capsule().fill(isFocused ? theme.accent : isSelected ? theme.surface.opacity(1.6) : .clear))
                .scaleEffect(isFocused ? 1.06 : 1)
                .animation(.easeOut(duration: 0.16), value: isFocused)
        }
    }
}

/// Every stream the addons returned, in their order: quality, addon, size. Picking one plays
/// it; the list stays underneath, so another source is one press away if that one fails.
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
                ForEach(Array(streams.enumerated()), id: \.offset) { _, stream in
                    Button { play(stream) } label: {
                        SourceRow(stream: stream)
                    }
                    .buttonStyle(SourceRowStyle())
                }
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

private struct SourceRowStyle: ButtonStyle {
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
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(isFocused ? theme.accent : theme.surface))
                .scaleEffect(isFocused ? 1.02 : 1)
                .animation(.easeOut(duration: 0.14), value: isFocused)
        }
    }
}

/// Which seasons to request. Seasons already requested or available show their status instead.
private struct SeasonRequestSheet: View {
    let seasons: [SeasonInfo]
    let request: ([Int]) -> Void
    @State private var chosen: Set<Int> = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Request Seasons").font(.title2.bold())
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(seasons, id: \.number) { season in
                        let open = season.availability.canRequest
                        Button {
                            if chosen.contains(season.number) { chosen.remove(season.number) } else { chosen.insert(season.number) }
                        } label: {
                            HStack {
                                Image(systemName: chosen.contains(season.number) ? "checkmark.circle.fill" : "circle")
                                Text(season.name)
                                Spacer()
                                Text(open ? "\(season.episodeCount) episodes" : TitleBadge(season.availability)?.label ?? "")
                                    .opacity(0.7)
                            }
                            .font(.system(size: 27, weight: .medium))
                        }
                        .buttonStyle(SourceRowStyle())
                        .disabled(!open)
                    }
                }
                .padding(20)
            }
            HStack(spacing: 22) {
                Button("Request \(chosen.count == 1 ? "1 Season" : "\(chosen.count) Seasons")") {
                    request(chosen.sorted())
                    dismiss()
                }
                .disabled(chosen.isEmpty)
                Button("All Seasons") {
                    request(seasons.filter(\.availability.canRequest).map(\.number))
                    dismiss()
                }
            }
            .buttonStyle(CompactButtonStyle())
        }
        .frame(width: 1100, height: 760)
    }
}
