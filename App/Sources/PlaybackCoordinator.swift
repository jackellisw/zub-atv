import AddonKit
import Observation
import SwiftUI
import ZenCache
import ZenCore
import ZenPlayer

/// The one way into playback: resolves the stream, then shows the player.
@Observable @MainActor
final class PlaybackCoordinator {
    enum Request: Identifiable {
        case resolving(MediaItem)
        case playing(MediaItem, PlaybackSession)
        case failed(MediaItem, String)

        var item: MediaItem {
            switch self {
            case .resolving(let item), .playing(let item, _), .failed(let item, _): item
            }
        }

        var id: ItemID { item.id }
    }

    var request: Request?
    /// Runs after a session ends, so the library picks up the new watched state.
    @ObservationIgnored var finished: () -> Void = {}

    private let server: any MediaServer
    private let store: LibraryStore
    private let reporter: PlaybackRouter
    @ObservationIgnored private var resolving: Task<Void, Never>?

    init(server: any MediaServer, store: LibraryStore, addonProgress: AddonProgressStore) {
        self.server = server
        self.store = store
        reporter = PlaybackRouter(server: server, addonProgress: addonProgress)
    }

    /// Plays a movie or an episode, from its resume point unless `fromStart`.
    /// An episode moves on to the next one when it ends.
    func play(item: MediaItem, fromStart: Bool = false) {
        resolving?.cancel()
        request = .resolving(item)
        let server = server
        let reporter = reporter
        let nextUp = item.kind == .episode ? nextEpisode() : nil
        resolving = Task {
            do {
                var source = try await server.playbackSource(for: item.id)
                if fromStart { source.startPosition = 0 }
                try Task.checkCancellation()
                request = .playing(item, PlaybackSession(source: source, reporter: reporter, nextUp: nextUp))
            } catch is CancellationError {
            } catch {
                request = .failed(item, Format.error(error))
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
    private func nextEpisode() -> @Sendable (PlaybackSource) async -> PlaybackSource? {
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

/// What the full-screen cover shows: the player, or the moment before it.
struct PlaybackView: View {
    let request: PlaybackCoordinator.Request
    let coordinator: PlaybackCoordinator
    @Environment(\.theme) private var theme

    var body: some View {
        switch request {
        case .playing(_, let session):
            PlayerScreen(session: session) { end in coordinator.ended(end) }
                .ignoresSafeArea()
        case .resolving(let item):
            ZStack {
                Color.black.ignoresSafeArea()
                ProgressView("Opening \(item.name)…")
            }
            .onExitCommand { coordinator.stop() }
        case .failed(let item, let message):
            VStack(alignment: .leading, spacing: 24) {
                Text(item.name).font(.title2.bold())
                Text(message).foregroundStyle(theme.warning)
                Button("Close") { coordinator.stop() }
                    .buttonStyle(CompactButtonStyle())
            }
            .padding(80)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.background.ignoresSafeArea())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("playback.failed")
            .onExitCommand { coordinator.stop() }
        }
    }
}
