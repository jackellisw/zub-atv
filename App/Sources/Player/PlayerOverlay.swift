import SwiftUI
import ZenCore
import ZenPlayer

/// Everything drawn over the video. It reads `PlayerController` and calls back into it;
/// remote input arrives through `PlayerViewController`.
struct PlayerOverlay: View {
    let controller: PlayerController
    let modeChanged: () -> Void
    let ended: (PlaybackEnd) -> Void

    private var mode: ControlsMode { controller.controls.mode }

    var body: some View {
        ZStack {
            Color.clear
            if controller.showsStats {
                StatsView(stats: controller.engine.stats)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 48).padding(.leading, 64)
            }
            PlaybackStatus(state: controller.engine.state)
            VStack(alignment: .trailing, spacing: 28) {
                Spacer()
                if let card = controller.overlay.card {
                    SegmentCardView(card: card, controller: controller)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 90)
                        .padding(.bottom, mode == .hidden ? 72 : 0)
                        .transition(.opacity)
                }
                if mode != .hidden, mode != .panel {
                    TransportBar(controller: controller)
                        .transition(.opacity)
                }
            }
            if mode == .panel {
                InfoPanel(controller: controller)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: mode)
        .animation(.easeOut(duration: 0.2), value: controller.overlay.card)
        .task { await controller.run() }
        .onChange(of: mode == .panel) { modeChanged() }
        .onChange(of: controller.end) { _, end in
            if let end { ended(end) }
        }
    }
}

// MARK: - Transport

private struct TransportBar: View {
    let controller: PlayerController

    var body: some View {
        let engine = controller.engine
        let duration = controller.duration ?? 0
        let target: TimeInterval? = if case .scrubbing(let scrub) = controller.controls.mode { scrub.target } else { nil }
        let shown = target ?? engine.currentTime
        VStack(alignment: .leading, spacing: 16) {
            Text(controller.source.title)
                .font(.system(size: 30, weight: .semibold))
                .lineLimit(1)
                .accessibilityIdentifier("player.title")
            ProgressTrack(
                position: engine.currentTime, target: target, duration: duration, buffered: engine.bufferedRange,
                preview: controller.preview, hasTrickplay: controller.source.trickplay != nil
            )
            HStack {
                Text(Clock.format(shown)).accessibilityIdentifier("player.elapsed")
                Spacer()
                Text("-" + Clock.format(max(0, duration - shown))).accessibilityIdentifier("player.remaining")
            }
            .font(.system(size: 24, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.8))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 90)
        .padding(.top, 48)
        .padding(.bottom, 56)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.transport")
    }
}

private struct ProgressTrack: View {
    let position: TimeInterval
    let target: TimeInterval?
    let duration: TimeInterval
    let buffered: ClosedRange<TimeInterval>?
    let preview: CGImage?
    let hasTrickplay: Bool

    private static let previewWidth: CGFloat = 384

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                if let buffered {
                    Capsule().fill(.white.opacity(0.35)).frame(width: width * fraction(buffered.upperBound))
                }
                Capsule().fill(.white).frame(width: width * fraction(position))
                if let target {
                    Capsule().fill(.white).frame(width: 6, height: 28).offset(x: width * fraction(target) - 3)
                    bubble(for: target)
                        .fixedSize()
                        // Clear of the title line above the track.
                        .position(x: bubbleCentre(target, in: width), y: -bubbleHeight / 2 - 72)
                }
            }
        }
        .frame(height: 8)
    }

    private var bubbleWidth: CGFloat { hasTrickplay ? Self.previewWidth : 140 }
    private var bubbleHeight: CGFloat { hasTrickplay ? Self.previewWidth * 9 / 16 + 44 : 44 }

    @ViewBuilder
    private func bubble(for time: TimeInterval) -> some View {
        VStack(spacing: 8) {
            if hasTrickplay {
                Group {
                    if let preview {
                        Image(decorative: preview, scale: 1).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Color.black.opacity(0.6)
                    }
                }
                .frame(width: Self.previewWidth, height: Self.previewWidth * 9 / 16)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.8), lineWidth: 2))
                .accessibilityElement()
                .accessibilityLabel(preview == nil ? "Loading preview" : "Preview")
                .accessibilityIdentifier("player.preview")
            }
            Text(Clock.format(time))
                .font(.system(size: 26, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .accessibilityIdentifier("player.scrubTime")
        }
    }

    private func bubbleCentre(_ time: TimeInterval, in width: CGFloat) -> CGFloat {
        min(max(width * fraction(time), bubbleWidth / 2), width - bubbleWidth / 2)
    }

    private func fraction(_ time: TimeInterval) -> CGFloat {
        duration > 0 ? CGFloat(min(max(time / duration, 0), 1)) : 0
    }
}

// MARK: - Segment card

private struct SegmentCardView: View {
    let card: SegmentOverlay.Card
    let controller: PlayerController

    var body: some View {
        switch card {
        case .skip(let segment):
            Text(Self.label(segment.kind))
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 34)
                .padding(.vertical, 16)
                .background(.white, in: Capsule())
                .accessibilityIdentifier("player.card.skip")
        case .upNext:
            let seconds = Int((controller.overlay.countdown(at: controller.engine.currentTime) ?? 0).rounded(.up))
            HStack(spacing: 20) {
                Text("\(seconds)")
                    .font(.system(size: 30, weight: .bold).monospacedDigit())
                    .frame(width: 64, height: 64)
                    .overlay(Circle().stroke(.white, lineWidth: 3))
                    .accessibilityIdentifier("player.card.countdown")
                VStack(alignment: .leading, spacing: 4) {
                    Text("Next Episode").font(.system(size: 28, weight: .semibold))
                    if let next = controller.next {
                        Text(next.title).font(.system(size: 22)).opacity(0.75).lineLimit(1)
                    }
                    Text("Menu to cancel").font(.system(size: 18)).opacity(0.55)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 26)
            .padding(.vertical, 18)
            .frame(maxWidth: 560, alignment: .leading)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).stroke(.white.opacity(0.9), lineWidth: 2))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("player.card.upNext")
        }
    }

    private static func label(_ kind: MediaSegment.Kind) -> String {
        switch kind {
        case .intro: "Skip Intro"
        case .recap: "Skip Recap"
        case .outro: "Skip Credits"
        case .preview: "Skip Preview"
        case .commercial: "Skip"
        }
    }
}

// MARK: - Info panel

private struct InfoPanel: View {
    let controller: PlayerController
    @FocusState private var focused: Row?
    @State private var placedFocus = false

    private enum Row: Hashable {
        case audio(Int), subtitlesOff, subtitle(Int), stats
    }

    var body: some View {
        let engine = controller.engine
        let source = controller.source
        VStack(alignment: .leading, spacing: 20) {
            Text(source.title)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .padding(.leading, 18)
                .accessibilityIdentifier("player.panel.title")
            columns(engine: engine, source: source)
        }
        .padding(32)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 28))
        .padding(.top, 48)
        .padding(.horizontal, 90)
        // Focus enters from UIKit next to wherever it last was, and SwiftUI's default-focus
        // hints do not apply to that. So the first arrival moves it to the playing audio track.
        .onChange(of: focused) { _, row in
            guard row != nil, !placedFocus else { return }
            placedFocus = true
            if let audio = controller.engine.selectedAudioIndex ?? controller.source.audio.first?.index {
                focused = .audio(audio)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.panel")
    }

    private func columns(engine: any PlayerEngine, source: PlaybackSource) -> some View {
        HStack(alignment: .top, spacing: 48) {
            PanelColumn(title: "Audio", rows: source.audio.count) {
                if source.audio.isEmpty { PanelEmpty() }
                ForEach(source.audio) { track in
                    PanelRow(name: track.displayName, detail: track.displayDetail, selected: engine.selectedAudioIndex == track.index) {
                        controller.selectAudio(track)
                    }
                    .focused($focused, equals: .audio(track.index))
                    .accessibilityIdentifier("player.audio.\(track.index)")
                }
            }
            PanelColumn(title: "Subtitles", rows: source.subtitles.count + 1) {
                PanelRow(name: "Off", detail: nil, selected: engine.selectedSubtitleIndex == nil) {
                    controller.selectSubtitle(nil)
                }
                .focused($focused, equals: .subtitlesOff)
                .accessibilityIdentifier("player.subtitle.off")
                ForEach(source.subtitles) { track in
                    PanelRow(name: track.displayName, detail: track.displayDetail, selected: engine.selectedSubtitleIndex == track.index) {
                        controller.selectSubtitle(track)
                    }
                    .focused($focused, equals: .subtitle(track.index))
                    .accessibilityIdentifier("player.subtitle.\(track.index)")
                }
            }
            PanelColumn(title: "Stats", rows: 1) {
                PanelRow(name: "Show Stats", detail: "Video, network, buffer", selected: controller.showsStats) {
                    controller.toggleStats()
                }
                .focused($focused, equals: .stats)
                .accessibilityIdentifier("player.stats.toggle")
            }
        }
    }
}

private struct PanelColumn<Rows: View>: View {
    let title: String
    /// More rows than fit (a remux with twenty subtitles) scroll in a fixed height; fewer
    /// stay a plain stack, so the panel is only as tall as its rows.
    let rowCount: Int
    let rows: Rows

    private static var rowsThatFit: Int { 7 }

    init(title: String, rows rowCount: Int, @ViewBuilder rows: () -> Rows) {
        self.title = title
        self.rowCount = rowCount
        self.rows = rows()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.leading, 18)
            if rowCount > Self.rowsThatFit {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) { rows }
                }
                .scrollClipDisabled()
                .frame(height: 440)
            } else {
                VStack(alignment: .leading, spacing: 2) { rows }
            }
        }
        .frame(width: 440, alignment: .leading)
    }
}

private struct PanelEmpty: View {
    var body: some View {
        Text("None").font(.system(size: 24)).foregroundStyle(.white.opacity(0.5)).padding(.leading, 18)
    }
}

private struct PanelRow: View {
    let name: String
    let detail: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "checkmark")
                    .font(.system(size: 20, weight: .bold))
                    .opacity(selected ? 1 : 0)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 26, weight: .medium))
                    if let detail, !detail.isEmpty {
                        Text(detail).font(.system(size: 20)).opacity(0.7).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        .buttonStyle(PanelRowStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Apple's player panel: plain rows, white with dark text under focus.
private struct PanelRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FocusRow(configuration: configuration)
    }

    private struct FocusRow: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : Color.white)
                .background(focused ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: focused)
        }
    }
}

// MARK: - Stats and status

private struct StatsView: View {
    let stats: PlayerStats

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
            ForEach(stats.rows, id: \.label) { row in
                GridRow {
                    Text(row.label).opacity(0.6)
                    Text(row.value)
                }
            }
        }
        .font(.system(size: 20, design: .monospaced))
        .foregroundStyle(.white)
        .padding(18)
        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.stats")
    }
}

private struct PlaybackStatus: View {
    let state: PlayerState

    var body: some View {
        switch state {
        case .loading, .buffering:
            ProgressView().scaleEffect(1.3).tint(.white)
        case .failed(let error):
            VStack(spacing: 10) {
                Text("This file can't be played").font(.system(size: 32, weight: .semibold))
                Text(Self.reason(error)).font(.system(size: 22)).opacity(0.7)
                Text("Press Menu to go back").font(.system(size: 20)).opacity(0.5)
            }
            .foregroundStyle(.white)
            .padding(36)
            .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 24))
            .accessibilityIdentifier("player.error")
        default:
            EmptyView()
        }
    }

    private static func reason(_ error: PlayerError) -> String {
        switch error {
        case .engineUnavailable(let reason), .playbackFailed(let reason): reason
        }
    }
}

enum Clock {
    /// `4:05`, or `1:04:05` past an hour.
    static func format(_ time: TimeInterval) -> String {
        let total = Int(time.rounded(.down))
        let (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }
}
