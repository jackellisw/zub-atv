import JellyfinKit
import Observation
import SwiftUI
import ZenCore

/// The one way into playback. For now it resolves the stream and shows what
/// the player will be given; the player replaces `PlaybackPlaceholder`.
@Observable @MainActor
final class PlaybackCoordinator {
    enum Request: Identifiable {
        case resolving(MediaItem)
        case ready(MediaItem, PlaybackSource)
        case failed(MediaItem, String)

        var item: MediaItem {
            switch self {
            case .resolving(let item), .ready(let item, _), .failed(let item, _): item
            }
        }

        var id: ItemID { item.id }
    }

    var request: Request?

    private let server: any MediaServer
    @ObservationIgnored private var resolving: Task<Void, Never>?

    init(server: any MediaServer) {
        self.server = server
    }

    /// Plays a movie or an episode, from its resume point unless `fromStart`.
    func play(item: MediaItem, fromStart: Bool = false) {
        resolving?.cancel()
        request = .resolving(item)
        let server = server
        resolving = Task {
            do {
                var source = try await server.playbackSource(for: item.id)
                if fromStart { source.startPosition = 0 }
                try Task.checkCancellation()
                request = .ready(item, source)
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
}

/// Stands in for the player: the resolved source's title, URL and tracks.
struct PlaybackPlaceholder: View {
    let request: PlaybackCoordinator.Request
    let close: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack(alignment: .topLeading) {
            theme.background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 28) {
                Text("Player placeholder")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                switch request {
                case .resolving(let item):
                    Text(item.name).font(.title2.bold())
                    ProgressView("Asking the server for the stream…")
                case .failed(let item, let message):
                    Text(item.name).font(.title2.bold())
                    Text(message).foregroundStyle(theme.warning)
                case .ready(_, let source):
                    details(source)
                }
                Button("Close", action: close)
                    .buttonStyle(CompactButtonStyle())
                    .accessibilityIdentifier("playback.close")
            }
            .padding(80)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("playback.placeholder")
        .onExitCommand(perform: close)
    }

    @ViewBuilder
    private func details(_ source: PlaybackSource) -> some View {
        Text(source.title).font(.title2.bold()).accessibilityIdentifier("playback.title")
        Text(redacted(source.url))
            .font(.system(size: 22, design: .monospaced))
            .foregroundStyle(theme.secondaryText)
            .lineLimit(2)
            .accessibilityIdentifier("playback.url")
        Text(summary(source)).font(.callout)
        HStack(alignment: .top, spacing: 80) {
            trackList("Audio", source.audio.map { track in
                [track.title ?? track.language, track.codec, track.channels.map { "\($0) ch" }, track.isDefault ? "default" : nil]
            })
            trackList("Subtitles", source.subtitles.map { track in
                [track.title ?? track.language, track.codec, track.isForced ? "forced" : nil, track.externalURL == nil ? nil : "external"]
            })
        }
    }

    /// The stream URL carries the access token; keep it off the screen.
    private func redacted(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        components.queryItems = components.queryItems?.map { item in
            item.name.lowercased() == "apikey" ? URLQueryItem(name: item.name, value: "hidden") : item
        }
        return components.string ?? url.absoluteString
    }

    private func summary(_ source: PlaybackSource) -> String {
        var parts: [String] = []
        if let video = source.video {
            parts.append("\(video.codec) \(video.width)×\(video.height)")
            if video.range.isHDR { parts.append("\(video.range)") }
            if let rate = video.frameRate { parts.append(String(format: "%.3f fps", rate)) }
        }
        if let container = source.container { parts.append(container) }
        parts.append(source.startPosition > 0 ? "starts at \(Format.timestamp(source.startPosition))" : "starts at the beginning")
        return parts.joined(separator: " · ")
    }

    private func trackList(_ title: String, _ rows: [[String?]]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if rows.isEmpty { Text("None").foregroundStyle(theme.secondaryText) }
            ForEach(rows.indices, id: \.self) { index in
                Text(rows[index].compactMap { $0 }.joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(theme.secondaryText)
            }
        }
    }
}
