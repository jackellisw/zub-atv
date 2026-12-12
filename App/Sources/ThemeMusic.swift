import AVFoundation
import os
import SwiftUI
import ZenCache
import ZenCore

/// A show's or movie's theme song while a page for it is on screen, the way Plex plays one.
/// Pages `want` the title's theme sources as they appear and `release` them as they go; the song
/// plays once, faded in, while at least one page wants it. A short grace before it stops means going
/// from a show to its episode or season and back never restarts or cuts it. Another show's page
/// fades it out and its own theme in. Playback and leaving the app fade it out for good: it does
/// not start again until every page for that show has gone.
///
/// The audio session is left alone, as the video players leave it, so the theme plays in the
/// app's default category; it fades out as a player opens, so the two never play together.
@MainActor
final class ThemeMusic {
    static let enabledKey = "themeMusic"
    static let volumeKey = "themeMusicVolume"
    private static let fade: TimeInterval = 1
    /// Fast fade when playback starts so the stereo AVAudioPlayer releases the HDMI audio route
    /// immediately instead of colliding with 5.1/7.1/Atmos output for a full second.
    private static let quickFade: TimeInterval = 0.18
    private static let grace = Duration.milliseconds(400)
    private static let log = Logger(subsystem: "io.github.jackellisw.zenmedia", category: "theme")

    private let cache: ThemeSongCache
    /// How many pages on screen want each title's theme.
    private var wants: [[ThemeSource]: Int] = [:]
    /// The title whose theme has the stage: loading, playing, finished or silenced.
    private var current: [ThemeSource]?
    private var player: AVAudioPlayer?
    private var loading: Task<Void, Never>?

    init(cache: ThemeSongCache) {
        self.cache = cache
    }

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }

    private static var volume: Float {
        (UserDefaults.standard.string(forKey: volumeKey).flatMap(ThemeVolume.init) ?? .medium).gain
    }

    func want(_ id: [ThemeSource]) {
        wants[id, default: 0] += 1
        guard current != id, Self.isEnabled else { return }
        fadeOut()
        current = id
        loading = Task { [weak self, cache] in
            guard let file = await cache.file(for: id), !Task.isCancelled else { return }
            let audioPlayer = await Task.detached(priority: .utility) {
                guard let p = try? AVAudioPlayer(contentsOf: file) else { return nil as AVAudioPlayer? }
                p.prepareToPlay()
                return p
            }.value
            guard !Task.isCancelled, let self, self.current == id, let audioPlayer else { return }
            self.start(audioPlayer, file: file)
        }
    }

    func release(_ id: [ThemeSource]) {
        guard let count = wants[id] else { return }
        wants[id] = count > 1 ? count - 1 : nil
        guard count == 1 else { return }
        Task {
            try? await Task.sleep(for: Self.grace)
            guard wants[id] == nil, current == id else { return }
            fadeOut()
            current = nil
        }
    }

    /// Playback is starting, the app is leaving the screen, or the setting went off.
    func silence() {
        fadeOut(duration: Self.quickFade)
    }

    /// The volume setting changed: the playing song fades to the new level.
    func volumeChanged() {
        player?.setVolume(Self.volume, fadeDuration: Self.fade)
        Self.log.notice("theme volume \(Self.volume, format: .fixed(precision: 2)): isPlaying \(self.player?.isPlaying ?? false)")
    }

    private func start(_ player: AVAudioPlayer, file: URL) {
        player.volume = 0
        player.play()
        player.setVolume(Self.volume, fadeDuration: Self.fade)
        self.player = player
        Self.log.notice("theme \(file.lastPathComponent, privacy: .public) started: volume \(Self.volume, format: .fixed(precision: 2)), isPlaying \(player.isPlaying), duration \(player.duration, format: .fixed(precision: 1)) s")
    }

    private func fadeOut(duration: TimeInterval = ThemeMusic.fade) {
        loading?.cancel()
        loading = nil
        guard let player else { return }
        self.player = nil
        Self.log.notice("theme \(player.url?.lastPathComponent ?? "?", privacy: .public) fading out: isPlaying \(player.isPlaying), currentTime \(player.currentTime, format: .fixed(precision: 1)) s")
        player.setVolume(0, fadeDuration: duration)
        Task {
            try? await Task.sleep(for: .seconds(duration))
            player.stop()
        }
    }
}

/// How loud theme songs play. Medium is the level they always had.
enum ThemeVolume: String {
    case low, medium, high

    /// 6 dB apart.
    var gain: Float {
        switch self {
        case .low: 0.25
        case .medium: 0.5
        case .high: 1
        }
    }

    /// Settings steps through the levels with one button.
    var next: ThemeVolume {
        switch self {
        case .low: .medium
        case .medium: .high
        case .high: .low
        }
    }

    var symbol: String {
        switch self {
        case .low: "speaker.wave.1"
        case .medium: "speaker.wave.2"
        case .high: "speaker.wave.3"
        }
    }
}

extension View {
    /// Plays the title's theme, from the first of `sources` that has one, while this page is on
    /// screen. No sources play nothing.
    func themeSong(_ sources: [ThemeSource]) -> some View {
        modifier(ThemeSongModifier(id: sources.isEmpty ? nil : sources))
    }
}

private struct ThemeSongModifier: ViewModifier {
    let id: [ThemeSource]?
    @Environment(Session.self) private var session
    @State private var visible = false
    /// The sources this page holds a want on.
    @State private var held: [ThemeSource]?

    func body(content: Content) -> some View {
        content
            .onAppear { visible = true; hold(id) }
            .onDisappear { visible = false; hold(nil) }
            .onChange(of: id) { hold(visible ? id : nil) }
    }

    private func hold(_ id: [ThemeSource]?) {
        guard id != held else { return }
        if let held { session.themes.release(held) }
        held = id
        if let id { session.themes.want(id) }
    }
}
