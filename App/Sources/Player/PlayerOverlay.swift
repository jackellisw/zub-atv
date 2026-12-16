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

    private var panelTab: PanelTab? {
        if case .panel(let tab) = mode { tab } else { nil }
    }

    private var showsScrubber: Bool {
        switch mode {
        case .scrubber, .scrubbing: true
        case .hidden, .panel: false
        }
    }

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
                // Isolated into a leaf view so 1 Hz `engine.stats` updates never invalidate `PlayerOverlay.body`.
                StatsOverlay(engine: controller.engine)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    // Below the panel hint while it shows: the two would overlap.
                    .padding(.top, showsScrubber ? 48 + PanelScale.tabHeight + 24 : 48).padding(.leading, 64)
            }
            PlaybackStatus(state: controller.engine.state)
            if controller.controls.isDoubleSpeed {
                Label("2×", systemImage: "forward.fill")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .glassEffect(.regular.tint(.black.opacity(0.3)), in: .capsule)
                    .padding(.top, 48).padding(.trailing, 80)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .accessibilityIdentifier("player.doubleSpeed")
            }
            VStack(alignment: .trailing, spacing: 28) {
                Spacer()
                if let card = controller.overlay.card {
                    SegmentCardView(card: card, controller: controller)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 80)
                        .padding(.bottom, showsScrubber ? 0 : 72)
                        .transition(.opacity)
                }
                if showsScrubber {
                    Scrubber(controller: controller)
                        .transition(.opacity.combined(with: .offset(y: 24)))
                }
            }
            if showsScrubber {
                // Static tab list (no `currentTime` or `stats` read) preserves leaf-view isolation.
                PanelHint(tabs: controller.availablePanelTabs)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
            }
            if let panelTab {
                OptionsPanel(controller: controller, tab: panelTab)
                    .transition(.opacity.combined(with: .offset(y: -40)))
            }
        }
        // Keyed on which layer shows, not on the tab or scrub target, so moving between tabs
        // re-renders nothing above the panel.
        .animation(.smooth(duration: 0.25), value: showsScrubber)
        .animation(.smooth(duration: 0.25), value: panelTab == nil)
        .animation(.easeOut(duration: 0.2), value: controller.overlay.card)
        .task { await controller.run() }
        .onChange(of: panelTab == nil) { modeChanged() }
        .onChange(of: keepsAwake, initial: true) { _, awake in
            UIApplication.shared.isIdleTimerDisabled = awake
        }
        .onChange(of: controller.end) { _, end in
            if let end { ended(end) }
        }
    }
}

// MARK: - Scrubber

/// Infuse's bottom chrome: the title and chapter, then a thin progress track with chapter marks,
/// then elapsed time, when playback ends, and time remaining.
private struct Scrubber: View {
    let controller: PlayerController

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(controller.source.title)
                    .font(.system(size: 34, weight: .bold))
                    .accessibilityIdentifier("player.title")
                ChapterName(controller: controller)
            }
            .lineLimit(1)
            // Isolated into its own leaf view so `currentTime` and `bufferedRange` updates never
            // re-evaluate the title row.
            Timeline(controller: controller)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
        .padding(.horizontal, 80)
        .padding(.top, 140)
        .padding(.bottom, 54)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.transport")
    }
}

/// The chapter at the play position, after the title.
private struct ChapterName: View {
    let controller: PlayerController

    var body: some View {
        if let name = controller.source.chapter(at: controller.engine.currentTime)?.name {
            Text(name)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(.white.opacity(0.65))
                .accessibilityIdentifier("player.chapter")
        }
    }
}

private struct Timeline: View {
    let controller: PlayerController

    var body: some View {
        let engine = controller.engine
        let duration = controller.duration ?? 0
        let target: TimeInterval? = if case .scrubbing(let scrub) = controller.controls.mode { scrub.target } else { nil }
        let shown = target ?? engine.currentTime
        VStack(spacing: 16) {
            ProgressTrack(
                position: engine.currentTime, target: target, duration: duration, buffered: engine.bufferedRange,
                chapters: controller.positiveChapterStarts,
                preview: controller.preview, hasTrickplay: controller.source.trickplay != nil,
                targetChapter: target.flatMap { controller.source.chapter(at: $0)?.name }
            )
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 12) {
                    Image(systemName: engine.state == .paused ? "pause.fill" : "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .accessibilityHidden(true)
                    Text(Clock.format(shown)).accessibilityIdentifier("player.elapsed")
                }
                Spacer()
                if controller.speed != 1 {
                    Text("\(PlayerPanel.trimmed(controller.speed))×")
                        .foregroundStyle(.white.opacity(0.7))
                        .accessibilityIdentifier("player.speed")
                }
                if let ends = Clock.endsAt(position: shown, duration: controller.duration, speed: controller.speed, now: .now) {
                    Text("Ends at \(Clock.timeOfDay(ends))")
                        .foregroundStyle(.white.opacity(0.7))
                        .accessibilityIdentifier("player.endsAt")
                }
                Spacer()
                Text("-" + Clock.format(max(0, duration - shown))).accessibilityIdentifier("player.remaining")
            }
            .font(.system(size: 26, weight: .semibold).monospacedDigit())
        }
    }
}

private struct ProgressTrack: View {
    let position: TimeInterval
    let target: TimeInterval?
    let duration: TimeInterval
    let buffered: ClosedRange<TimeInterval>?
    let chapters: [TimeInterval]
    let preview: CGImage?
    let hasTrickplay: Bool
    let targetChapter: String?

    private static let height: CGFloat = 10
    private static let previewWidth: CGFloat = 400

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                    if let buffered {
                        Rectangle().fill(.white.opacity(0.4)).frame(width: width * fraction(buffered.upperBound))
                    }
                    Rectangle().fill(.white).frame(width: width * fraction(position))
                    ForEach(chapters, id: \.self) { start in
                        Rectangle().fill(.black.opacity(0.55)).frame(width: 3).offset(x: width * fraction(start) - 1.5)
                    }
                }
                .frame(height: Self.height)
                .clipShape(Capsule())
                if let target {
                    Capsule().fill(.white)
                        .frame(width: 6, height: 36)
                        .shadow(color: .black.opacity(0.4), radius: 4)
                        .offset(x: width * fraction(target) - 3)
                    bubble(for: target)
                        .fixedSize()
                        .position(x: bubbleCentre(target, in: width), y: -bubbleHeight / 2 - 28)
                }
            }
        }
        .frame(height: Self.height)
    }

    private var bubbleWidth: CGFloat { hasTrickplay ? Self.previewWidth : 180 }
    private var bubbleHeight: CGFloat { (hasTrickplay ? Self.previewWidth * 9 / 16 : 0) + (targetChapter == nil ? 56 : 90) }

    /// The trickplay frame at the target, its time, and its chapter, on one glass card.
    private func bubble(for time: TimeInterval) -> some View {
        VStack(spacing: 6) {
            if hasTrickplay {
                Group {
                    if let preview {
                        Image(decorative: preview, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Color.black.opacity(0.5)
                    }
                }
                .frame(width: Self.previewWidth, height: Self.previewWidth * 9 / 16)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityElement()
                .accessibilityLabel(preview == nil ? "Loading preview" : "Preview")
                .accessibilityIdentifier("player.preview")
            }
            Text(Clock.format(time))
                .font(.system(size: 28, weight: .bold).monospacedDigit())
                .accessibilityIdentifier("player.scrubTime")
            if let targetChapter {
                Text(targetChapter)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .frame(maxWidth: bubbleWidth - 24)
            }
        }
        .padding(hasTrickplay ? 8 : 12)
        .padding(.bottom, 4)
        .glassEffect(.regular.tint(.black.opacity(0.3)), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func bubbleCentre(_ time: TimeInterval, in width: CGFloat) -> CGFloat {
        min(max(width * fraction(time), bubbleWidth / 2), width - bubbleWidth / 2)
    }

    private func fraction(_ time: TimeInterval) -> CGFloat {
        duration > 0 ? CGFloat(min(max(time / duration, 0), 1)) : 0
    }
}

/// The options panel's sizes, measured from Infuse 8 on a 1920-point screen
/// (docs/research/infuse-player.md): tabs and rows at tvOS's callout size, small print at caption 2.
private enum PanelScale {
    static let text: CGFloat = 31
    static let detail: CGFloat = 23
    static let title: CGFloat = 46
    static let tabHeight: CGFloat = 72
}

/// While the scrubber shows, the panel's tab names wait faintly at the top, as in Apple's player:
/// a swipe down opens them. They are as large as the open panel's tabs.
private struct PanelHint: View {
    let tabs: [PanelTab]

    var body: some View {
        HStack(spacing: 40) {
            Image(systemName: "chevron.down")
                .font(.system(size: 27, weight: .bold))
            ForEach(tabs, id: \.self) { Text($0.title) }
        }
        .font(.system(size: PanelScale.text, weight: .semibold))
        .foregroundStyle(.white.opacity(0.75))
        .padding(.horizontal, 40)
        .frame(height: PanelScale.tabHeight)
        .glassEffect(.regular.tint(.black.opacity(0.25)), in: .capsule)
        .padding(.top, 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Swipe down for options")
        .accessibilityIdentifier("player.panelHint")
    }
}

// MARK: - Options panel

private enum PanelFocus: Hashable {
    case tab(PanelTab)
    case row(String)
}

/// Swiped down from the top: a glass sheet with the tabs across its top and the open tab's
/// columns below. Focus moving along the tabs switches the tab; Back or up past the tabs closes it.
private struct OptionsPanel: View {
    let controller: PlayerController
    let tab: PanelTab
    @FocusState private var focus: PanelFocus?

    /// A column title and four rows.
    private static let contentHeight: CGFloat = 424

    private var inRows: Bool {
        if case .row? = focus { true } else { false }
    }

    var body: some View {
        let tabs = controller.availablePanelTabs
        let sections = controller.panelSections(for: tab)
        VStack(spacing: 30) {
            HStack(spacing: 8) {
                ForEach(tabs, id: \.self) { item in
                    Button { focus = .tab(item) } label: { Text(item.title) }
                        .buttonStyle(TabStyle(selected: item == tab))
                        // From the rows, up reaches the open tab only, wherever it sits above them.
                        .disabled(inRows && item != tab)
                        .focused($focus, equals: .tab(item))
                        .accessibilityIdentifier("player.tab.\(item.rawValue)")
                        .accessibilityAddTraits(item == tab ? .isSelected : [])
                }
            }
            .focusSection()
            // Nothing sits above the tabs, so up there closes the panel.
            .onMoveCommand { direction in
                if direction == .up { controller.handle(.up) }
            }
            TabContent(controller: controller, tab: tab, sections: sections, focus: $focus)
                .frame(height: Self.contentHeight, alignment: .top)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 48)
        .padding(.top, 28)
        .padding(.bottom, 36)
        .glassEffect(.regular.tint(.black.opacity(0.4)), in: RoundedRectangle(cornerRadius: 52, style: .continuous))
        .padding(.top, 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 800)
                .ignoresSafeArea()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player.panel")
        .onChange(of: focus) { previous, focused in
            switch (previous, focused) {
            case (_, .tab(let item)?) where item != tab:
                controller.show(item)
            // Down from the tabs lands on the column's chosen row, not whichever is nearest.
            case (.tab?, .row(let id)?):
                let column = sections.first { $0.rows.contains { $0.id == id } }
                if let chosen = column?.rows.first(where: \.isSelected), chosen.id != id { focus = .row(chosen.id) }
            default:
                break
            }
        }
        // Focus arrives from UIKit a little after the panel appears, so place it until it lands.
        .task {
            for _ in 0..<15 where focus == nil {
                focus = .tab(tab)
                try? await Task.sleep(for: .milliseconds(35))
            }
        }
    }
}

private struct TabContent: View {
    /// Room either side of the chapter cards for the focused one to lift into.
    static let cardInset: CGFloat = 24

    let controller: PlayerController
    let tab: PanelTab
    let sections: [PanelSection]
    let focus: FocusState<PanelFocus?>.Binding

    var body: some View {
        HStack(alignment: .top, spacing: 64) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 14) {
                    Text(section.title.uppercased())
                        .font(.system(size: PanelScale.detail, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .padding(.leading, tab == .info ? 0 : section.rows.first.map(isCard) == true ? Self.cardInset : ChoiceRow.textInset)
                    column(section)
                }
                .frame(maxWidth: section.rows.first.map(isCard) == true ? .infinity : nil, alignment: .leading)
            }
        }
        // Full width, so down from any tab finds the rows.
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
    }

    @ViewBuilder
    private func column(_ section: PanelSection) -> some View {
        if section.rows.first.map(isCard) == true {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 40) {
                    ForEach(section.rows) { row in
                        ChapterCard(controller: controller, row: row)
                            .focused(focus, equals: .row(row.id))
                    }
                }
                .padding(.vertical, 24)
                .padding(.horizontal, Self.cardInset)
            }
        } else if tab == .info {
            InfoColumn(rows: section.rows)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(section.rows) { row in
                        if case .stepper(let value, let down, let up) = row.control {
                            StepperRow(row: row, value: value, focus: focus) { controller.perform($0 ? up : down) }
                        } else {
                            ChoiceRow(row: row) { if case .choice(let action, _) = row.control { controller.perform(action) } }
                                .focused(focus, equals: .row(row.id))
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(width: narrow ? ChoiceRow.narrowWidth : ChoiceRow.width)
        }
    }

    private var narrow: Bool {
        sections.count > 2 || sections.contains { $0.rows.first.map(isCard) == true }
    }

    private func isCard(_ row: PanelRow) -> Bool {
        if case .chapter = row.control { true } else { false }
    }
}

/// Info's read-only lines: the title large, then label and value pairs.
private struct InfoColumn: View {
    let rows: [PanelRow]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 14) {
            ForEach(rows) { row in
                if let detail = row.detail {
                    GridRow {
                        Text(row.title).foregroundStyle(.white.opacity(0.6))
                        Text(detail).accessibilityIdentifier("player.\(row.id)")
                    }
                    .font(.system(size: PanelScale.text, weight: .medium))
                } else {
                    Text(row.title)
                        .font(.system(size: PanelScale.title, weight: .bold))
                        .lineLimit(2)
                        .gridCellColumns(2)
                        .accessibilityIdentifier("player.\(row.id)")
                }
            }
        }
        .frame(maxWidth: 800, alignment: .leading)
    }
}

/// A choice in a column: a fixed checkmark column and a text column, so names, details and
/// checkmarks line up whatever the column's length.
private struct ChoiceRow: View {
    static let width: CGFloat = 680
    /// Beside two more columns, or beside the chapter cards.
    static let narrowWidth: CGFloat = 500
    static let height: CGFloat = 88
    static let inset: CGFloat = 24
    private static let checkWidth: CGFloat = 32
    private static let gap: CGFloat = 16
    /// Where a row's text starts, so the column title sits over it.
    static let textInset = inset + checkWidth + gap

    let row: PanelRow
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(alignment: .firstTextBaseline, spacing: Self.gap) {
                Image(systemName: "checkmark")
                    .font(.system(size: 26, weight: .bold))
                    .frame(width: Self.checkWidth)
                    .opacity(row.isSelected ? 1 : 0)
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title).font(.system(size: PanelScale.text, weight: .medium))
                    if let detail = row.detail, !detail.isEmpty {
                        Text(detail).font(.system(size: PanelScale.detail)).opacity(0.7)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Self.inset)
            .frame(height: Self.height)
        }
        .buttonStyle(RowStyle())
        .accessibilityIdentifier("player.\(row.id)")
        .accessibilityAddTraits(row.isSelected ? .isSelected : [])
    }
}

/// A delay: its name, then a button either side of the value that steps it down or up.
private struct StepperRow: View {
    let row: PanelRow
    let value: String
    let focus: FocusState<PanelFocus?>.Binding
    let step: (_ up: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(row.title).font(.system(size: PanelScale.text, weight: .medium))
            HStack(spacing: 20) {
                button("minus", up: false)
                Text(value)
                    .font(.system(size: PanelScale.text, weight: .semibold).monospacedDigit())
                    .frame(minWidth: 144)
                    .accessibilityIdentifier("player.\(row.id).value")
                button("plus", up: true)
            }
            if let detail = row.detail {
                Text(detail).font(.system(size: PanelScale.detail)).opacity(0.7)
            }
        }
        .padding(.leading, ChoiceRow.textInset)
        .padding(.vertical, 8)
    }

    private func button(_ symbol: String, up: Bool) -> some View {
        Button { step(up) } label: {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .bold))
                .frame(width: 76, height: 76)
        }
        .buttonStyle(RoundStyle())
        .focused(focus, equals: .row("\(row.id).\(up ? "up" : "down")"))
        .accessibilityIdentifier("player.\(row.id).\(up ? "up" : "down")")
        .accessibilityLabel(up ? "Later" : "Earlier")
    }
}

/// A round glass button, white under focus.
private struct RoundStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration)
    }

    private struct Styled: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : .white)
                .controlFill(focused ? .solid(.white) : .glass(), in: .circle)
                .scaleEffect(focused ? 1.1 : 1)
                .animation(.easeOut(duration: 0.12), value: focused)
        }
    }
}

/// A chapter: its trickplay frame where the server has them, name and start time. The card
/// lifts under focus, as tvOS cards do.
private struct ChapterCard: View {
    static let size = CGSize(width: 416, height: 234)

    let controller: PlayerController
    let row: PanelRow
    @State private var image: CGImage?

    var body: some View {
        Button {
            if case .chapter(let action, _, _) = row.control { controller.perform(action) }
        } label: {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let image {
                        Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom)
                    }
                }
                .frame(width: Self.size.width, height: Self.size.height)
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).font(.system(size: 29, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 8) {
                        Text(row.detail ?? "").monospacedDigit()
                        if row.isSelected { Text("· Now Playing") }
                    }
                    .font(.system(size: PanelScale.detail, weight: .medium))
                    .opacity(0.75)
                }
                .foregroundStyle(.white)
                .padding(16)
            }
            .frame(width: Self.size.width, height: Self.size.height)
        }
        .buttonStyle(.card)
        .accessibilityIdentifier("player.\(row.id)")
        .accessibilityLabel("\(row.title), \(row.detail ?? "")")
        .accessibilityAddTraits(row.isSelected ? .isSelected : [])
        .task(id: row.id) {
            guard case .chapter(_, let start, _) = row.control else { return }
            // A frame a few seconds in, past the black that often opens a chapter.
            image = await controller.thumbnail(at: start + 5)
        }
    }
}

/// A panel tab: plain text, a glass capsule while it is the open tab, white under focus.
private struct TabStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, selected: selected)
    }

    private struct Styled: View {
        let configuration: Configuration
        let selected: Bool
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .font(.system(size: PanelScale.text, weight: .semibold))
                .foregroundStyle(focused ? Color.black : .white.opacity(selected ? 1 : 0.6))
                .padding(.horizontal, 28)
                .frame(height: PanelScale.tabHeight)
                .controlFill(focused ? .solid(.white) : selected ? .glass(tint: .white.opacity(0.18)) : .none, in: .capsule)
                .scaleEffect(focused ? 1.06 : 1)
                .animation(.easeOut(duration: 0.12), value: focused)
        }
    }
}

/// Apple's menu rows: plain, white with dark text under focus.
private struct RowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FocusRow(configuration: configuration)
    }

    private struct FocusRow: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : Color.white)
                .background(focused ? Color.white : Color.clear, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.12), value: focused)
        }
    }
}

extension PanelTab {
    var title: String {
        switch self {
        case .info: "Info"
        case .subtitles: "Subtitles"
        case .audio: "Audio"
        case .video: "Video"
        case .chapters: "Chapters"
        }
    }
}

extension PlaybackSource {
    /// The chapter playing at `time`.
    func chapter(at time: TimeInterval) -> Chapter? {
        chapters.last { $0.start <= time }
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
            HStack(spacing: 20) {
                UpNextCountdown(controller: controller)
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

// MARK: - Stats and status

/// Isolates `engine.currentTime` observation so the `.glassEffect` Up Next card doesn't rebuild at 4 Hz.
private struct UpNextCountdown: View {
    let controller: PlayerController

    var body: some View {
        let seconds = Int((controller.overlay.countdown(at: controller.engine.currentTime) ?? 0).rounded(.up))
        Text("\(seconds)")
            .font(.system(size: 30, weight: .bold).monospacedDigit())
            .frame(width: 64, height: 64)
            .overlay(Circle().stroke(.white, lineWidth: 3))
            .accessibilityIdentifier("player.card.countdown")
    }
}

/// Isolates `engine.stats` observation from `PlayerOverlay.body`.
private struct StatsOverlay: View {
    let engine: any PlayerEngine

    var body: some View {
        StatsView(stats: engine.stats)
    }
}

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
