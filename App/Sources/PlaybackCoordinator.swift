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

    /// Plays a movie or an episode, from its resume point unless `fromStart`.
    /// An episode moves on to the next one when it ends.
    func play(item: MediaItem, fromStart: Bool = false) {
        let server = server
        let nextUp = item.kind == .episode ? nextEpisode() : nil
        play(Title(id: item.id.rawValue, name: item.name)) {
            var source = try await server.playbackSource(for: item.id)
            if fromStart { source.startPosition = 0 }
            return (source, nextUp)
        }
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
        request = nil
        finished()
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
            PlayerScreen(session: session) { end in coordinator.ended(end) }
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
