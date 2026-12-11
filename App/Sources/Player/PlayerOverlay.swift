import SwiftUI
import UIKit
import ZenCore
import ZenPlayer

/// Everything drawn over the video. It reads `PlayerController` and calls back into it;
/// remote input arrives through `PlayerViewController`.
struct PlayerOverlay: View {
    let controller: PlayerController
    let modeChanged: () -> Void
    let ended: (PlaybackEnd) -> Void

    private var mode: ControlsMode { controller.controls.mode }
    private var barFocused: Bool { if case .buttons = mode { true } else { false } }

    /// Neither engine holds off the screensaver on its own: mpv knows nothing of tvOS, and
    /// AVPlayer only does so when it is bound to AVPlayerViewController. Paused lets it come back.
    private var keepsAwake: Bool {
        switch controller.engine.state {
        case .loading, .playing, .buffering: true
        case .idle, .paused, .ended, .failed: false
        }
    }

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
                if mode != .hidden {
                    TransportBar(controller: controller)
                        .transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: mode)
        .animation(.easeOut(duration: 0.2), value: controller.overlay.card)
        .task { await controller.run() }
        .onChange(of: barFocused) { modeChanged() }
        .onChange(of: keepsAwake, initial: true) { _, awake in
            UIApplication.shared.isIdleTimerDisabled = awake
        }
        .onChange(of: controller.end) { _, end in
            if let end { ended(end) }
        }
    }
}

// MARK: - Transport

private struct TransportBar: View {
    let controller: PlayerController

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(controller.source.title)
                .font(.system(size: 30, weight: .semibold))
                .lineLimit(1)
                .accessibilityIdentifier("player.title")
            // Isolated into its own leaf view so `currentTime` and `bufferedRange` updates
            // never re-evaluate the title, gradient, or Liquid Glass buttons and track menus.
            TransportTimeline(controller: controller)
            BarButtons(controller: controller)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 90)
        .padding(.top, 48)
        .padding(.bottom, 40)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.transport")
    }
}

private struct TransportTimeline: View {
    let controller: PlayerController

    var body: some View {
        let engine = controller.engine
        let duration = controller.duration ?? 0
        let target: TimeInterval? = if case .scrubbing(let scrub) = controller.controls.mode { scrub.target } else { nil }
        let shown = target ?? engine.currentTime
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
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(.white.opacity(0.9), lineWidth: 2))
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

// MARK: - Bar buttons and track menus

private enum BarFocus: Hashable {
    case subtitles, audio, stats
    /// Nil is Off.
    case subtitleRow(Int?)
    case audioRow(Int)
}

/// Subtitles, Audio and Stats at the right end of the transport bar, as in Apple's player.
/// Subtitles and Audio open a track menu above themselves.
private struct BarButtons: View {
    let controller: PlayerController
    @FocusState private var focused: BarFocus?
    /// Where focus goes on the buttons: the first one, or the one whose menu just closed.
    @State private var home = BarFocus.subtitles

    private var openMenu: TrackMenu? {
        if case .buttons(let menu) = controller.controls.mode { menu } else { nil }
    }

    var body: some View {
        HStack(spacing: 20) {
            if let name = focusedName {
                Text(name)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.trailing, 6)
            }
            menuButton(.subtitles, focus: .subtitles, symbol: "captions.bubble", name: "Subtitles")
            menuButton(.audio, focus: .audio, symbol: "speaker.wave.2", name: "Audio")
                .disabled(controller.source.audio.isEmpty)
            BarButton(symbol: "chart.bar.xaxis", name: "Stats", on: controller.showsStats) { controller.toggleStats() }
                .focused($focused, equals: .stats)
                .disabled(openMenu != nil)
                .accessibilityIdentifier("player.button.stats")
        }
        // Focus arrives from UIKit next to wherever it last was, and a menu's rows turn
        // focusable a little after they appear, so place it until it lands.
        .task(id: controller.controls.mode) {
            guard case .buttons = controller.controls.mode else {
                home = .subtitles
                return
            }
            for _ in 0..<15 {
                guard let wanted, focused != wanted else { return }
                focused = wanted
                try? await Task.sleep(for: .milliseconds(35))
            }
        }
    }

    private var focusedName: String? {
        switch focused {
        case .subtitles?: "Subtitles"
        case .audio?: "Audio"
        case .stats?: controller.showsStats ? "Hide Stats" : "Show Stats"
        default: nil
        }
    }

    /// The button, or the current track in the open menu.
    private var wanted: BarFocus? {
        guard case .buttons(let menu) = controller.controls.mode else { return nil }
        let engine = controller.engine
        let source = controller.source
        switch menu {
        case nil:
            return home
        case .subtitles?:
            let shown = engine.selectedSubtitleIndex.flatMap { index in source.subtitles.contains { $0.index == index } ? index : nil }
            return .subtitleRow(shown)
        case .audio?:
            return (engine.selectedAudioIndex ?? source.audio.first?.index).map(BarFocus.audioRow)
        }
    }

    private func menuButton(_ menu: TrackMenu, focus: BarFocus, symbol: String, name: String) -> some View {
        BarButton(symbol: symbol, name: name, on: false) {
            home = focus
            controller.open(menu)
        }
        .focused($focused, equals: focus)
        .disabled(openMenu != nil)
        .accessibilityIdentifier("player.button.\(name.lowercased())")
        .overlay(alignment: .bottomTrailing) {
            if openMenu == menu {
                TrackMenuView(title: name, rows: rows(for: menu), focused: $focused)
                    .offset(y: -(BarButton.size + 24))
                    .accessibilityIdentifier("player.menu.\(name.lowercased())")
                    .transition(.opacity)
            }
        }
    }

    private func rows(for menu: TrackMenu) -> [TrackMenuView.Row] {
        let engine = controller.engine
        let source = controller.source
        switch menu {
        case .subtitles:
            let off = TrackMenuView.Row(
                focus: .subtitleRow(nil), name: "Off", detail: nil, selected: engine.selectedSubtitleIndex == nil,
                identifier: "player.subtitle.off"
            ) { controller.selectSubtitle(nil) }
            return [off] + source.subtitles.map { track in
                TrackMenuView.Row(
                    focus: .subtitleRow(track.index), name: track.displayName, detail: track.displayDetail,
                    selected: engine.selectedSubtitleIndex == track.index, identifier: "player.subtitle.\(track.index)"
                ) { controller.selectSubtitle(track) }
            }
        case .audio:
            return source.audio.map { track in
                TrackMenuView.Row(
                    focus: .audioRow(track.index), name: track.displayName, detail: track.displayDetail,
                    selected: engine.selectedAudioIndex == track.index, identifier: "player.audio.\(track.index)"
                ) { controller.selectAudio(track) }
            }
        }
    }
}

private struct BarButton: View {
    static let size: CGFloat = 64

    let symbol: String
    let name: String
    let on: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .semibold))
                .frame(width: Self.size, height: Self.size)
        }
        .buttonStyle(BarButtonStyle(on: on))
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A round glass button: white with a dark symbol under focus, brighter while its toggle is on.
private struct BarButtonStyle: ButtonStyle {
    let on: Bool

    func makeBody(configuration: Configuration) -> some View {
        RoundButton(configuration: configuration, on: on)
    }

    private struct RoundButton: View {
        let configuration: Configuration
        let on: Bool
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : Color.white)
                .controlFill(focused ? .solid(.white) : .glass(tint: on ? .white.opacity(0.45) : nil), in: .circle)
                .scaleEffect(focused ? (configuration.isPressed ? 1.04 : 1.12) : 1)
                .animation(.easeOut(duration: 0.12), value: focused)
        }
    }
}

/// A track list above its button. Every row has the same height and the same two columns,
/// a fixed checkmark column and a text column, and the title sits over the text column, so
/// names, details and checkmarks line up whatever the title's length or the track count.
private struct TrackMenuView: View {
    struct Row: Identifiable {
        let focus: BarFocus
        let name: String
        let detail: String?
        let selected: Bool
        let identifier: String
        let choose: () -> Void

        var id: BarFocus { focus }
    }

    let title: String
    let rows: [Row]
    let focused: FocusState<BarFocus?>.Binding

    private static let width: CGFloat = 600
    private static let rowHeight: CGFloat = 80
    private static let rowSpacing: CGFloat = 4
    /// More rows than this scroll, with half of the next one showing.
    private static let rowsShown = 7
    private static let inset: CGFloat = 20
    private static let padding: CGFloat = 14
    /// The panel's corners, and inside them the focused row's, share one centre.
    private static let radius: CGFloat = 36
    static let rowRadius = radius - padding
    private static let checkWidth: CGFloat = 28
    private static let gap: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.leading, Self.inset + Self.checkWidth + Self.gap)
                .padding(.top, 6)
            if rows.count > Self.rowsShown {
                ScrollView { list }
                    .frame(height: (CGFloat(Self.rowsShown) + 0.5) * (Self.rowHeight + Self.rowSpacing))
            } else {
                list
            }
        }
        .padding(Self.padding)
        .frame(width: Self.width)
        // Darkened a little, so a list of names reads over the brightest picture.
        .glassEffect(.regular.tint(.black.opacity(0.35)), in: RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var list: some View {
        VStack(spacing: Self.rowSpacing) {
            ForEach(rows) { row in
                Button(action: row.choose) { label(row) }
                    .buttonStyle(MenuRowStyle())
                    .focused(focused, equals: row.focus)
                    .accessibilityIdentifier(row.identifier)
                    .accessibilityAddTraits(row.selected ? .isSelected : [])
            }
        }
    }

    private func label(_ row: Row) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.gap) {
            Image(systemName: "checkmark")
                .font(.system(size: 22, weight: .bold))
                .frame(width: Self.checkWidth)
                .opacity(row.selected ? 1 : 0)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.name)
                    .font(.system(size: 26, weight: .medium))
                if let detail = row.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 20))
                        .opacity(0.7)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Self.inset)
        .frame(height: Self.rowHeight)
    }
}

/// Apple's menu rows: plain, white with dark text under focus.
private struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FocusRow(configuration: configuration)
    }

    private struct FocusRow: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : Color.white)
                .background(focused ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: TrackMenuView.rowRadius, style: .continuous))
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
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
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
