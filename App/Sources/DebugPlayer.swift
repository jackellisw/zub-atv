import os
import SwiftUI
import ZenCore
import ZenPlayer

/// A full-screen player opened from launch arguments, for checking the engine without the rest of the app:
///
///     -ZenPlayURL <url>               the file to play
///     -ZenPlayStart <seconds>         start position
///     -ZenPlaySubtitle <index>        subtitle stream index to show
///     -ZenPlayExternalSubtitle <url>  a sidecar subtitle, listed as stream index 100
///     -ZenPlayAudio <index|off>       audio stream index to play
///     -ZenPlaySeeks <s,s,...>         absolute seeks, each 3 s after the previous one lands
@MainActor
final class DebugPlayer {
    let engine: MPVEngine
    private let source: PlaybackSource
    private let subtitle: Int?
    private let audio: String?
    private let seeks: [TimeInterval]

    init?(arguments defaults: UserDefaults = .standard) {
        guard let url = defaults.string(forKey: "ZenPlayURL").flatMap(URL.init(string:)) else { return nil }
        let created = ContinuousClock.now
        engine = MPVEngine()
        log.notice("engine created in \(created.duration(to: .now) / .milliseconds(1), format: .fixed(precision: 0), privacy: .public) ms")
        let sidecar = defaults.string(forKey: "ZenPlayExternalSubtitle").flatMap(URL.init(string:)).map {
            SubtitleTrack(index: 100, title: "Sidecar", codec: $0.pathExtension, externalURL: $0)
        }
        source = PlaybackSource(
            url: url, origin: .addon(addonID: "debug", contentID: url.absoluteString), title: url.lastPathComponent,
            subtitles: sidecar.map { [$0] } ?? [], startPosition: defaults.double(forKey: "ZenPlayStart")
        )
        subtitle = defaults.object(forKey: "ZenPlaySubtitle") != nil ? defaults.integer(forKey: "ZenPlaySubtitle") : nil
        audio = defaults.string(forKey: "ZenPlayAudio")
        seeks = (defaults.string(forKey: "ZenPlaySeeks") ?? "").split(separator: ",").compactMap { Double($0) }
    }

    func run() async {
        log.notice("debug play \(self.source.url.absoluteString, privacy: .public)")
        engine.load(source)
        if let subtitle { engine.selectSubtitle(subtitle) }
        if let audio { engine.selectAudio(Int(audio)) }
        async let _ = logStats()
        guard await wait(for: { $0.state == .playing }) else { return }
        for target in seeks {
            try? await Task.sleep(for: .seconds(3))
            let previous = engine.stats.lastSeekTime
            log.notice("debug seek to \(target, privacy: .public)")
            engine.seek(to: target)
            guard await wait(for: { $0.stats.lastSeekTime != previous }) else { return }
        }
        log.notice("debug script done")
    }

    private func logStats() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            let cached = self.engine.bufferedRange.map { String(format: "%.1f-%.1f", $0.lowerBound, $0.upperBound) } ?? "-"
            log.notice("stats state=\(String(describing: self.engine.state), privacy: .public) t=\(self.engine.currentTime, format: .fixed(precision: 2), privacy: .public) cached=\(cached, privacy: .public) aid=\(self.engine.selectedAudioIndex ?? -1, privacy: .public) sid=\(self.engine.selectedSubtitleIndex ?? -1, privacy: .public) \(self.engine.stats.description, privacy: .public)")
        }
    }

    /// Polls `condition` every 20 ms for up to 20 s; false on timeout or failure.
    private func wait(for condition: (MPVEngine) -> Bool) async -> Bool {
        for _ in 0..<1000 {
            if condition(engine) { return true }
            if case .failed(let error) = engine.state {
                log.error("debug play failed: \(String(describing: error), privacy: .public)")
                return false
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        log.error("debug play timed out in state \(String(describing: self.engine.state), privacy: .public)")
        return false
    }
}

struct DebugPlayerView: View {
    let player: DebugPlayer

    var body: some View {
        ZStack(alignment: .topLeading) {
            VideoSurface(view: player.engine.videoView).ignoresSafeArea()
            Text(verbatim: "\(player.engine.state)  \(String(format: "%.1f", player.engine.currentTime))s\n\(player.engine.stats)")
                .font(.system(size: 20, design: .monospaced))
                .foregroundStyle(.white)
                .padding(12)
                .background(.black.opacity(0.6))
        }
        .task { await player.run() }
    }
}

private struct VideoSurface: UIViewRepresentable {
    let view: UIView
    func makeUIView(context: Context) -> UIView { view }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

private let log = Logger(subsystem: "ZenPlayer", category: "debug")
