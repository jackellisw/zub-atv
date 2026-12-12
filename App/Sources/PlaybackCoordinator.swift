import AddonKit
import Observation
import SwiftUI
import ZenCache
import ZenCore
import ZenPlayer

/// The one way into playback: resolves the stream, then shows the player.
@Observable @MainActor
final class PlaybackCoordinator {
    /// What is being played: a library item or an addon title. `name` labels the wait and any failure.
    struct Title: Hashable, Sendable {
        var id: String
        var name: String
    }

    enum Request: Identifiable {
        case resolving(Title)
        case playing(Title, PlaybackSession)
        case failed(Title, String)

        var title: Title {
            switch self {
            case .resolving(let title), .playing(let title, _), .failed(let title, _): title
            }
        }

        var id: String { title.id }
    }

    typealias NextUp = @Sendable (PlaybackSource) async -> PlaybackSource?

    var request: Request?
    /// Runs after a session ends, so the library picks up the new watched state.
    @ObservationIgnored var finished: () -> Void = {}
    /// Counts saves to the addon progress store, which may land after the player has closed.
    private(set) var addonProgressSaves = 0

    private let server: any MediaServer
    private let store: LibraryStore
    private let reporter: PlaybackRouter
    private let themes: ThemeMusic
    @ObservationIgnored private var resolving: Task<Void, Never>?
    @ObservationIgnored private var saves: Task<Void, Never>?
    /// Reused across plays so mpv/MoltenVK and AVPlayer stay warm instead of re-initializing cold every time.
    @ObservationIgnored private var warmEngine: SwitchingEngine?
    @ObservationIgnored private var warmUpTask: Task<Void, Never>?
    /// Cached stores avoid synchronous UserDefaults JSON decoding on every play start.
    @ObservationIgnored let preferences = TrackPreferencesStore()
    @ObservationIgnored let playerSettings = PlayerSettingsStore()
    /// Up to 4 pre-resolved `PlaybackSource`s so browsing episodes on DetailsView keeps them warm.
    @ObservationIgnored private var prefetched: [ItemID: Prefetch] = [:]
    @ObservationIgnored private var prefetchOrder: [ItemID] = []
    private static let maxPrefetched = 4

    private struct Prefetch {
        let itemID: ItemID
        let expires: ContinuousClock.Instant
        let task: Task<PlaybackSource, Error>
        var resolved: PlaybackSource?
    }

    init(server: any MediaServer, store: LibraryStore, addonProgress: AddonProgressStore, themes: ThemeMusic) {
        self.server = server
        self.store = store
        self.themes = themes
        let (saved, save) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        reporter = PlaybackRouter(server: server, addonProgress: addonProgress) { save.yield() }
        saves = Task { [weak self] in
            for await _ in saved { self?.addonProgressSaves += 1 }
        }
    }

    /// Returns the shared warm playback engine, creating it on first use.
    func engine() -> SwitchingEngine {
        warmUpTask?.cancel()
        warmUpTask = nil
        if let warmEngine { return warmEngine }
        let engine = SwitchingEngine()
        warmEngine = engine
        return engine
    }

    /// Pre-warms libmpv / MoltenVK shortly after launch settles so the very first Play press
    /// never stalls on cold engine initialization.
    func warmUpAfterLaunch() {
        guard warmEngine == nil, warmUpTask == nil else { return }
        warmUpTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled, let self, self.warmEngine == nil else { return }
            let engine = self.engine()
            engine.warmUp()
        }
    }

    /// Pre-resolves playback info while the viewer is on DetailsView so pressing Play starts
    /// immediately without waiting for 3 server round-trips.
    func prefetch(item: MediaItem) {
        let now = ContinuousClock.now
        if let existing = prefetched[item.id], now < existing.expires {
            return
        }
        let server = server
        let id = item.id
        let expires = now + .seconds(90)
        let task = Task<PlaybackSource, Error> {
            try await server.playbackSource(for: id)
        }
        prefetched[id]?.task.cancel()
        prefetched[id] = Prefetch(itemID: id, expires: expires, task: task, resolved: nil)
        prefetchOrder.removeAll { $0 == id }
        prefetchOrder.append(id)
        while prefetchOrder.count > Self.maxPrefetched {
            let evicted = prefetchOrder.removeFirst()
            prefetched.removeValue(forKey: evicted)?.task.cancel()
        }
        Task { [weak self] in
            guard let source = try? await task.value,
                  let self, self.prefetched[id]?.task == task
            else { return }
            self.prefetched[id]?.resolved = source
        }
    }

    /// Plays a movie or an episode, from its resume point unless `fromStart`.
    /// An episode moves on to the next one when it ends.
    func play(item: MediaItem, fromStart: Bool = false) {
        let server = server
        let nextUp = item.kind == .episode ? nextEpisode() : nil
        let title = Title(id: item.id.rawValue, name: item.name)
        let now = ContinuousClock.now
        let match = prefetched.removeValue(forKey: item.id).flatMap { now < $0.expires ? $0 : nil }
        prefetchOrder.removeAll { $0 == item.id }

        // Instant start path: if DetailsView already finished pre-resolving, skip the
        // loading screen completely and open the player in the same frame.
        if var ready = match?.resolved {
            if fromStart { ready.startPosition = 0 }
            playResolved(title, source: ready, nextUp: nextUp)
            return
        }

        let inFlight = match?.task
        play(title) {
            var source: PlaybackSource
            if let inFlight {
                source = try await inFlight.value
            } else {
                source = try await server.playbackSource(for: item.id)
            }
            if fromStart { source.startPosition = 0 }
            return (source, nextUp)
        }
    }

    /// Opens the player immediately for a source that is already resolved, skipping the loading card flash.
    func playResolved(_ title: Title, source: PlaybackSource, nextUp: NextUp? = nil) {
        resolving?.cancel()
        themes.silence()
        request = .playing(title, PlaybackSession(source: source, reporter: reporter, nextUp: nextUp))
    }

    /// Shows the wait while `resolve` finds the source, then the player, or the error in plain words.
    func play(_ title: Title, resolve: @escaping @Sendable () async throws -> (PlaybackSource, NextUp?)) {
        resolving?.cancel()
        themes.silence()
        request = .resolving(title)
        let reporter = reporter
        resolving = Task {
            do {
                let (source, nextUp) = try await resolve()
                try Task.checkCancellation()
                request = .playing(title, PlaybackSession(source: source, reporter: reporter, nextUp: nextUp))
            } catch is CancellationError {
            } catch {
                request = .failed(title, Format.error(error))
            }
        }
    }

    func stop() {
        resolving?.cancel()
        request = nil
    }

    func ended(_ end: PlaybackEnd) {
        cancelPrefetches()
        request = nil
        finished()
    }

    func close() {
        warmUpTask?.cancel()
        warmUpTask = nil
        resolving?.cancel()
        cancelPrefetches()
        saves?.cancel()
        warmEngine?.stop()
        warmEngine = nil
    }

    private func cancelPrefetches() {
        for entry in prefetched.values { entry.task.cancel() }
        prefetched.removeAll()
        prefetchOrder.removeAll()
    }

    /// The episode after the one that just played, in broadcast order from the cache.
    private func nextEpisode() -> NextUp {
        let store = store
        let server = server
        return { current in
            guard case .server(let id, _, _) = current.origin, let series = current.seriesID,
                  let episodes = try? store.fetch(.episodes(ofSeries: series)),
                  let index = episodes.firstIndex(where: { $0.id == id }), index + 1 < episodes.count
            else { return nil }
            return try? await server.playbackSource(for: episodes[index + 1].id)
        }
    }
}

/// What the full-screen cover shows: the player, or a glass card for the moment before it.
struct PlaybackView: View {
    let request: PlaybackCoordinator.Request
    let coordinator: PlaybackCoordinator
    @Environment(\.theme) private var theme

    var body: some View {
        switch request {
        case .playing(_, let session):
            PlayerScreen(
                session: session, engine: coordinator.engine(),
                preferences: coordinator.preferences, settings: coordinator.playerSettings
            ) { end in coordinator.ended(end) }
                .ignoresSafeArea()
        case .resolving(let title):
            card {
                ProgressView("Opening \(title.name)…")
            }
            .onExitCommand { coordinator.stop() }
        case .failed(let title, let message):
            card {
                VStack(alignment: .leading, spacing: 24) {
                    Text(title.name).font(.title2.bold())
                    Text(message).foregroundStyle(theme.warning)
                    Button("Close") { coordinator.stop() }
                        .buttonStyle(CompactButtonStyle())
                }
                .frame(maxWidth: 1000, alignment: .leading)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("playback.failed")
            .onExitCommand { coordinator.stop() }
        }
    }

    private func card(@ViewBuilder content: () -> some View) -> some View {
        content()
            .padding(56)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(LookBackground())
    }
}
