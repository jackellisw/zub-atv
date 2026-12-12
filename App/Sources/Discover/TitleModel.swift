import AddonKit
import Foundation
import Observation
import SeerrKit
import ZenCore
import ZenDiscover

/// A TMDB title the server does not have: Seerr's details, the addon streams for the movie
/// or the chosen episode, and the Seerr request.
@Observable @MainActor
final class TitleModel {
    enum Streams: Equatable {
        /// No addon is installed, or TMDB has no IMDb id to ask addons with.
        case unavailable
        case searching
        /// Best first, in addon order. Empty when no addon has the title.
        case found([AddonStream])

        var firstStream: AddonStream? {
            if case .found(let list) = self { list.first } else { nil }
        }
    }

    let title: DiscoverTitle
    private(set) var details: TitleDetails?
    /// Rotten Tomatoes' and IMDb's scores, once Seerr answers; nil when no source knows the title.
    private(set) var ratings: TitleRatings?
    /// For a show: the episode Play and Sources are for.
    private(set) var episode: EpisodeRef?
    private(set) var episodes: [Int: [EpisodeInfo]] = [:]
    private(set) var streams = Streams.searching
    /// Seconds into the movie or episode where it was left.
    private(set) var resume: TimeInterval = 0
    /// Fetching the request sheet's options, or sending a request.
    private(set) var requesting = false
    /// The request sheet's starting point while it is open.
    var requestFlow: RequestFlow?
    private(set) var failure: String?

    private let seerr: SeerrAccount
    private let addons: AddonLibrary
    private let progress: AddonProgressStore
    private let playback: PlaybackCoordinator
    @ObservationIgnored private var lookup: Task<[AddonStream], Never>?
    @ObservationIgnored private var childTasks: [Task<Void, Never>] = []

    func cancelTasks() {
        lookup?.cancel()
        lookup = nil
        for task in childTasks { task.cancel() }
        childTasks.removeAll()
    }

    init(title: DiscoverTitle, session: Session) {
        self.title = title
        seerr = session.seerr
        addons = session.addons
        progress = session.addonProgress
        playback = session.playback
    }

    var isShow: Bool { title.mediaType == .tv }
    var seasons: [SeasonInfo] { details?.seasons ?? [] }
    var availability: Availability { details?.summary.availability ?? title.availability }
    private var hasAddons: Bool { !addons.installed.isEmpty }

    var canRequest: Bool {
        guard details != nil else { return false }
        return isShow ? seasons.contains { $0.availability.canRequest } : availability.canRequest
    }

    /// The movie, or the chosen episode, the way addons are asked for it.
    var content: ContentID? {
        guard let imdb = details?.imdbID else { return nil }
        guard isShow else { return .movie(imdb: imdb) }
        return episode.map { $0.content(imdb: imdb) }
    }

    func load() async {
        guard details == nil else { return }
        let title = title
        let seerr = seerr
        childTasks.append(Task { [weak self] in
            let fetched = try? await seerr.call { try await $0.ratings(title.mediaType, tmdbID: title.tmdbID) }
            guard !Task.isCancelled else { return }
            self?.ratings = fetched
        })
        do {
            details = try await seerr.call { try await $0.details(title.mediaType, tmdbID: title.tmdbID) }
        } catch {
            failure = SeerrAccount.describe(error)
            streams = .unavailable
            return
        }
        if isShow {
            episode = details?.imdbID.flatMap { progress.episodeToPlay(imdb: $0, seasons: seasons) } ?? seasons.firstEpisode
        }
        findStreams()
        if let season = episode?.season { await loadEpisodes(season) }
    }

    func loadEpisodes(_ season: Int) async {
        guard episodes[season] == nil else { return }
        let id = title.tmdbID
        if let list = try? await seerr.call({ try await $0.episodes(tmdbID: id, season: season) }) {
            episodes[season] = list
        }
    }

    // MARK: Playing

    /// Plays `stream`, or the first stream the addons return. Without one, the player's
    /// failure screen says why.
    func play(_ stream: AddonStream? = nil) {
        let name = playerTitle(episode)
        guard let content, let lookup else {
            let reason = unplayable ?? .none
            playback.play(.init(id: title.id, name: name)) { throw reason }
            return
        }
        let start = progress.resumePosition(for: content)
        let next = isShow ? nextEpisodes() : nil
        // Instant start path when the viewer picked a specific stream (or streams are already loaded):
        // skip the `.resolving` loading card flash completely.
        if let chosen = stream ?? (streams.firstStream) {
            playback.playResolved(
                .init(id: content.stremioID, name: name),
                source: chosen.playbackSource(for: content, title: name, startPosition: start),
                nextUp: next?(chosen.bingeGroup)
            )
            return
        }
        playback.play(.init(id: content.stremioID, name: name)) {
            guard let chosen = await lookup.value.first else { throw NoStream.none }
            return (chosen.playbackSource(for: content, title: name, startPosition: start), next?(chosen.bingeGroup))
        }
    }

    /// Picks an episode in the list and plays it.
    func play(episode ref: EpisodeRef) {
        episode = ref
        findStreams()
        play()
    }

    /// Progress was saved after the player closed: where it stopped is now the resume point,
    /// and a finished episode moves Play on to the next one.
    func progressChanged() {
        if isShow, let imdb = details?.imdbID, let next = progress.episodeToPlay(imdb: imdb, seasons: seasons), next != episode {
            episode = next
            findStreams()
            Task { await loadEpisodes(next.season) }
        } else {
            resume = content.map(progress.resumePosition) ?? 0
        }
    }

    private func findStreams() {
        lookup?.cancel()
        resume = content.map(progress.resumePosition) ?? 0
        guard let content, hasAddons else {
            lookup = nil
            streams = .unavailable
            return
        }
        streams = .searching
        let addons = addons
        let task = Task { await addons.streams(for: content) }
        lookup = task
        childTasks.append(Task { [weak self] in
            let found = await task.value
            guard !Task.isCancelled, let self, self.lookup == task else { return }
            self.streams = .found(found)
        })
    }

    func playerTitle(_ ref: EpisodeRef?) -> String {
        guard let ref else { return title.title }
        let name = episodes[ref.season]?.first { $0.number == ref.episode }?.name
        return [title.title, ref.label, name].compactMap { $0 }.joined(separator: " · ")
    }

    /// Automatic next episode: the episode after the one that ended, from the stream in the
    /// same binge group when an addon marks one (the same release), else the first.
    private func nextEpisodes() -> @Sendable (String?) -> PlaybackCoordinator.NextUp {
        let (seasons, addons, imdb, show) = (seasons, addons, details?.imdbID, title.title)
        return { group in
            { current in
                guard let imdb, case .addon(_, let id) = current.origin,
                      case .episode(_, let season, let number)? = ContentID(stremioID: id),
                      let ref = seasons.episode(after: EpisodeRef(season: season, episode: number))
                else { return nil }
                let content = ref.content(imdb: imdb)
                let streams = await addons.streams(for: content)
                let stream = streams.first { group != nil && $0.bingeGroup == group } ?? streams.first
                return stream?.playbackSource(for: content, title: "\(show) · \(ref.label)")
            }
        }
    }

    /// Why there is no Play, once the details are in and the addons have answered.
    var unplayable: NoStream? {
        guard let details else { return nil }
        switch streams {
        case .found(let streams) where streams.isEmpty: return NoStream.none
        case .unavailable: return details.imdbID == nil ? .noIMDbID : .noAddons
        default: return nil
        }
    }

    enum NoStream: LocalizedError {
        case none, noAddons, noIMDbID

        var errorDescription: String? {
            switch self {
            case .none: "None of your addons has a stream for this."
            case .noAddons: "Add an addon in Settings to play titles your server doesn't have."
            case .noIMDbID: "TMDB has no IMDb id for this, so addons can't look it up."
            }
        }
    }

    // MARK: Requesting

    /// Asks Seerr what the request sheet should offer, then opens it, or sends the request
    /// straight away when there is nothing to ask.
    func startRequest() {
        guard let details, !requesting else { return }
        requesting = true
        failure = nil
        Task {
            do {
                let flow = try await seerr.call { try await $0.requestFlow(for: details) }
                if flow.asksNothing {
                    await send(flow.draft)
                } else {
                    requestFlow = flow
                }
            } catch {
                failure = SeerrAccount.describe(error)
            }
            requesting = false
        }
    }

    func request(_ draft: RequestDraft) {
        requesting = true
        Task {
            await send(draft)
            requesting = false
        }
    }

    private func send(_ draft: RequestDraft) async {
        failure = nil
        do {
            _ = try await seerr.call { try await $0.request(draft) }
        } catch SeerrError.alreadyRequested {
            // Someone else asked first; the refreshed status below shows it.
        } catch {
            failure = SeerrAccount.describe(error)
            return
        }
        let title = title
        if let fresh = try? await seerr.call({ try await $0.details(title.mediaType, tmdbID: title.tmdbID) }) {
            details = fresh
        }
    }
}
