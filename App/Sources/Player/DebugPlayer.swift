import AddonKit
import JellyfinKit
import os
import SwiftUI
import ZenCore
import ZenPlayer

/// The player screen opened straight from launch arguments, for checking it without the rest of the app:
///
///     -ZenPlayURL <url>               a file to play
///     -ZenPlayItem <name>             a movie or episode on the Jellyfin server named in the launch
///                                     environment (JELLYFIN_URL, JELLYFIN_USER, JELLYFIN_PASSWORD).
///                                     Progress is reported to it and an episode moves on to the next.
///     -ZenPlayStart <seconds>         start position, instead of the server's resume point
///     -ZenFakeSegments YES            an intro at 5–20 s and an outro over the last 20 s, on every source
///     -ZenFakeTracks YES              two more audio tracks and nine more subtitles, some with long titles
///     -ZenShowStats YES               the stats overlay from the start
///     -ZenForgetChoices YES           forget remembered tracks and player settings first
///     -ZenPlaySubtitle <index>        subtitle stream index to show, instead of the remembered choice
///     -ZenPlayExternalSubtitle <url>  a sidecar subtitle for -ZenPlayURL, listed as stream index 100
///     -ZenPlayAudio <index|off>       audio stream index to play
///     -ZenPlaySeeks <s,s,...>         absolute seeks, each 3 s after the previous one lands
///     -ZenEngine <native|mpv>         play through this engine whatever the engine rule picks. Native
///                                     needs a server item or a -ZenPlayURL MP4 or MOV, played as the file.
@MainActor
final class DebugPlayer {
    private enum Target {
        case url(URL)
        case item(String)
    }

    private let target: Target
    private let defaults: UserDefaults
    private let environment: [String: String]
    private let fakeSegments: Bool
    private let engine: EngineKind?

    init?(arguments defaults: UserDefaults = .standard, environment: [String: String]? = nil) {
        if let url = defaults.string(forKey: "ZenPlayURL").flatMap(URL.init(string:)) {
            target = .url(url)
        } else if let name = defaults.string(forKey: "ZenPlayItem") {
            target = .item(name)
        } else {
            return nil
        }
        self.defaults = defaults
        self.environment = environment ?? ProcessInfo.processInfo.environment
        fakeSegments = defaults.bool(forKey: "ZenFakeSegments")
        engine = defaults.string(forKey: "ZenEngine").flatMap(EngineKind.init(rawValue:))
    }

    func makeController() async throws -> PlayerController {
        let session = try await session()
        let created = ContinuousClock.now
        let engine = SwitchingEngine(forced: engine)
        log.notice("engine created in \(created.duration(to: .now) / .milliseconds(1), format: .fixed(precision: 0), privacy: .public) ms")
        if defaults.bool(forKey: "ZenForgetChoices") {
            for key in ["trackPreferences", "playerSettings"] { defaults.removeObject(forKey: key) }
        }
        let controller = PlayerController(
            session: session, engine: engine, preferences: TrackPreferencesStore(), settings: PlayerSettingsStore()
        )
        if defaults.bool(forKey: "ZenShowStats") { controller.perform(.showStats(true)) }
        return controller
    }

    private func session() async throws -> PlaybackSession {
        let progress = AddonProgressStore(backing: UserDefaults.standard)
        let start = defaults.object(forKey: "ZenPlayStart") != nil ? defaults.double(forKey: "ZenPlayStart") : nil
        switch target {
        case .url(let url):
            let sidecar = defaults.string(forKey: "ZenPlayExternalSubtitle").flatMap(URL.init(string:)).map {
                SubtitleTrack(index: 100, title: "Sidecar", codec: $0.pathExtension, externalURL: $0)
            }
            let file = ["mp4", "m4v", "mov", "m3u8"].contains(url.pathExtension.lowercased())
            let source = PlaybackSource(
                url: url, origin: .addon(addonID: "debug", contentID: url.absoluteString), title: url.lastPathComponent,
                subtitles: sidecar.map { [$0] } ?? [], startPosition: start ?? 0,
                native: file ? NativeSource(delivery: .file, variants: [.init(audioIndex: nil, url: url)]) : nil
            )
            return PlaybackSession(source: fake(source), reporter: PlaybackRouter(server: nil, addonProgress: progress))
        case .item(let name):
            let server = try await signIn()
            let item = try await Self.find(name, on: server)
            var source = try await server.playbackSource(for: item.id)
            if let start { source.startPosition = start }
            log.notice("debug play item \(item.name, privacy: .public) (\(item.id.rawValue, privacy: .public)) from \(source.startPosition, privacy: .public) s")
            let fakeSegments = fakeSegments
            return PlaybackSession(
                source: fake(source),
                reporter: PlaybackRouter(server: server, addonProgress: progress),
                nextUp: item.kind == .episode ? { @Sendable current in await Self.episode(after: current, on: server, fakeSegments: fakeSegments) } : nil
            )
        }
    }

    /// Initial track overrides, scripted seeks, and a stats line a second for scripts/player-smoke.sh,
    /// for as long as the player is on screen.
    func script(_ controller: PlayerController) async {
        await withDiscardingTaskGroup { group in
            group.addTask { await self.logStats(controller) }
            await self.overrideAndSeek(controller.engine)
        }
    }

    private func overrideAndSeek(_ engine: any PlayerEngine) async {
        guard await wait(for: { $0.state != .idle }, in: engine) else { return }
        if defaults.object(forKey: "ZenPlaySubtitle") != nil { engine.selectSubtitle(defaults.integer(forKey: "ZenPlaySubtitle")) }
        if let audio = defaults.string(forKey: "ZenPlayAudio") { engine.selectAudio(Int(audio)) }
        guard await wait(for: { $0.state == .playing }, in: engine) else { return }
        let seeks = (defaults.string(forKey: "ZenPlaySeeks") ?? "").split(separator: ",").compactMap { Double($0) }
        for target in seeks {
            try? await Task.sleep(for: .seconds(3))
            let previous = engine.stats.lastSeekTime
            log.notice("debug seek to \(target, privacy: .public)")
            engine.seek(to: target)
            guard await wait(for: { $0.stats.lastSeekTime != previous }, in: engine) else { return }
        }
        log.notice("debug script done")
    }

    private func signIn() async throws -> JellyfinServer {
        guard let address = environment["JELLYFIN_URL"], let user = environment["JELLYFIN_USER"],
              let password = environment["JELLYFIN_PASSWORD"] else { throw DebugError.noCredentials }
        let signIn = JellyfinSignIn(device: ClientDevice(name: "Zen Media debug", id: "zen-debug-player", appVersion: "0.1"))
        let account = try await signIn.signIn(to: signIn.checkAddress(address), username: user, password: password)
        return JellyfinServer(account: account, device: signIn.device)
    }

    private static func find(_ name: String, on server: JellyfinServer) async throws -> MediaItem {
        for library in try await server.libraries() {
            for try await page in server.allItems(in: library) {
                if let item = page.first(where: { [.movie, .episode].contains($0.kind) && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                    return item
                }
            }
        }
        throw DebugError.notFound(name)
    }

    /// The episode after `current` in broadcast order, across seasons.
    private nonisolated static func episode(after current: PlaybackSource, on server: JellyfinServer, fakeSegments: Bool) async -> PlaybackSource? {
        guard case .server(let item, _, _) = current.origin, let series = current.seriesID else { return nil }
        do {
            var episodes: [MediaItem] = []
            for season in try await server.children(of: series) {
                episodes += try await server.children(of: season.id)
            }
            guard let index = episodes.firstIndex(where: { $0.id == item }), index + 1 < episodes.count else { return nil }
            let next = try await server.playbackSource(for: episodes[index + 1].id)
            return fakeSegments ? withFakeSegments(next) : next
        } catch {
            log.error("next episode lookup failed: \(error, privacy: .public)")
            return nil
        }
    }

    private func fake(_ source: PlaybackSource) -> PlaybackSource {
        var source = fakeSegments ? Self.withFakeSegments(source) : source
        if defaults.bool(forKey: "ZenFakeTracks") {
            source.audio += Self.fakeAudio
            source.subtitles += Self.fakeSubtitles
        }
        return source
    }

    /// Listed after the file's own tracks, to see a long menu; the file has no such streams.
    private static let fakeAudio = [
        AudioTrack(index: 200, language: "jpn", title: "Director's Commentary with the Cast and the Whole Crew", codec: "eac3", channels: 6),
        AudioTrack(index: 201, language: "deu", codec: "truehd", channels: 8),
    ]

    private static let fakeSubtitles = [
        SubtitleTrack(index: 200, language: "fre", title: "Forced Narrative (Signs and Songs Only, Theatrical Cut)", codec: "ass", isForced: true),
        SubtitleTrack(index: 201, language: "spa", title: "Latin American", codec: "subrip"),
        SubtitleTrack(index: 202, language: "por", title: "Brazilian", codec: "pgssub"),
        SubtitleTrack(index: 203, language: "deu", codec: "subrip"),
        SubtitleTrack(index: 204, language: "ita", title: "SDH", codec: "subrip"),
        SubtitleTrack(index: 205, language: "jpn", codec: "pgssub"),
        SubtitleTrack(index: 206, language: "kor", codec: "subrip"),
        SubtitleTrack(index: 207, language: "chi", title: "Simplified Chinese with an unusually long descriptive title", codec: "subrip"),
        SubtitleTrack(index: 208, codec: "webvtt"),
    ]

    /// The test server has no segment provider.
    private nonisolated static func withFakeSegments(_ source: PlaybackSource) -> PlaybackSource {
        guard let runtime = source.runtime, runtime > 40 else { return source }
        var source = source
        source.segments = [MediaSegment(kind: .intro, start: 5, end: 20), MediaSegment(kind: .outro, start: runtime - 20, end: runtime)]
        return source
    }

    private func logStats(_ controller: PlayerController) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            let engine = controller.engine
            let cached = engine.bufferedRange.map { String(format: "%.1f-%.1f", $0.lowerBound, $0.upperBound) } ?? "-"
            log.notice("stats state=\(String(describing: engine.state), privacy: .public) t=\(engine.currentTime, format: .fixed(precision: 2), privacy: .public) cached=\(cached, privacy: .public) aid=\(engine.selectedAudioIndex ?? -1, privacy: .public) sid=\(engine.selectedSubtitleIndex ?? -1, privacy: .public) \(engine.stats.description, privacy: .public)")
        }
    }

    /// Polls `condition` every 20 ms for up to 20 s; false on timeout or failure.
    private func wait(for condition: (any PlayerEngine) -> Bool, in engine: any PlayerEngine) async -> Bool {
        for _ in 0..<1000 {
            if condition(engine) { return true }
            if case .failed(let error) = engine.state {
                log.error("debug play failed: \(String(describing: error), privacy: .public)")
                return false
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        log.error("debug play timed out in state \(String(describing: engine.state), privacy: .public)")
        return false
    }
}

private enum DebugError: Error, CustomStringConvertible {
    case noCredentials
    case notFound(String)

    var description: String {
        switch self {
        case .noCredentials: "-ZenPlayItem needs JELLYFIN_URL, JELLYFIN_USER and JELLYFIN_PASSWORD in the launch environment"
        case .notFound(let name): "no movie or episode named \(name)"
        }
    }
}

/// Shows the player in a full-screen cover, as the app does, so UI tests meet the
/// presentation's own handling of Back.
struct DebugPlayerView: View {
    let player: DebugPlayer
    @State private var phase = Phase.opening

    private enum Phase {
        case opening
        case playing(PlayerController)
        case failed(String)
        case ended(PlaybackEnd)
    }

    var body: some View {
        content.fullScreenCover(isPresented: playing) {
            if case .playing(let controller) = phase {
                PlayerScreen(controller: controller) { end in phase = .ended(end) }
                    .ignoresSafeArea()
                    .task { await player.script(controller) }
            }
        }
    }

    /// The player closes itself through `onDismiss`. Dismissed any other way, the session ends there.
    private var playing: Binding<Bool> {
        Binding(
            get: { if case .playing = phase { true } else { false } },
            set: { presented in
                guard !presented, case .playing(let controller) = phase else { return }
                controller.exit()
                if let end = controller.end { phase = .ended(end) }
            }
        )
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .opening, .playing:
            ProgressView("Opening…")
                .task {
                    do {
                        phase = .playing(try await player.makeController())
                    } catch {
                        log.error("debug play failed: \(String(describing: error), privacy: .public)")
                        phase = .failed(String(describing: error))
                    }
                }
        case .failed(let message):
            Text(message).foregroundStyle(.red).padding(80)
        case .ended(let end):
            VStack(spacing: 12) {
                Text(end.source.title).font(.title3)
                Text("Stopped at \(Clock.format(end.position))\(end.watched ? ", watched" : "")")
                    .accessibilityIdentifier("debug.ended")
            }
            .onAppear {
                log.notice("debug session ended: \(end.source.title, privacy: .public) at \(end.position, privacy: .public) s watched=\(end.watched, privacy: .public)")
            }
        }
    }
}

private let log = Logger(subsystem: "ZenPlayer", category: "debug")
