import SwiftUI
import ZenCore

/// A show's season tabs, each name on one line: a long one shrinks a little, then ends in an
/// ellipsis. The row scrolls sideways when the tabs outgrow the screen. Focus coming into the
/// row, from above or below, lands on the selected tab; moving it along the row selects each
/// tab it reaches. `menu` fills a tab's long-press menu.
struct SeasonTabs<ID: Hashable, Menu: View>: View {
    let seasons: [(id: ID, name: String)]
    @Binding var selected: ID?
    @ViewBuilder var menu: (ID) -> Menu
    @FocusState private var focused: ID?

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                HStack(spacing: 14) {
                    ForEach(seasons, id: \.id) { season in
                        Button(season.name) { selected = season.id }
                            .buttonStyle(SeasonTabStyle(isSelected: season.id == selected))
                            .focused($focused, equals: season.id)
                            .contextMenu { menu(season.id) }
                            .id(season.id)
                    }
                }
                .padding(.vertical, 6)
            }
            .scrollClipDisabled()
            // A tab's name, not its capsule, lines up with the page's margin.
            .padding(.horizontal, -SeasonTabStyle.inset)
            // Only as far as it takes to show the selected tab, so the row opening at an early
            // season starts at the margin rather than cutting the tabs before it off the screen.
            .onAppear { if let selected { scroller.scrollTo(selected) } }
        }
        .focusSection()
        // Focus enters on whichever tab is nearest, then moves on to the selected one. (defaultFocus
        // would say this directly, but it also takes the page's first focus away from Play.)
        .onChange(of: focused) { old, new in
            guard let new else { return }
            if old == nil, let selected, new != selected { focused = selected } else { selected = new }
        }
    }
}

extension SeasonTabs where Menu == EmptyView {
    init(seasons: [(id: ID, name: String)], selected: Binding<ID?>) {
        self.init(seasons: seasons, selected: selected) { _ in EmptyView() }
    }
}

private struct SeasonTabStyle: ButtonStyle {
    /// Under a quarter of the screen: "Season 2: The Long Name of the Arc" fits whole.
    static let maxWidth: CGFloat = 420
    static let inset: CGFloat = 22

    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Styled(configuration: configuration, isSelected: isSelected)
    }

    private struct Styled: View {
        let configuration: Configuration
        let isSelected: Bool
        @Environment(\.isFocused) private var isFocused
        @Environment(\.theme) private var theme

        var body: some View {
            WidthCap(width: SeasonTabStyle.maxWidth) {
                configuration.label
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .font(.system(size: 24, weight: .semibold))
            .padding(.horizontal, SeasonTabStyle.inset)
            .padding(.vertical, 11)
            .foregroundStyle(isFocused ? theme.onAccent : isSelected ? theme.text : theme.secondaryText)
            .controlFill(isFocused ? theme.focusFill : isSelected ? .glass(tint: .white.opacity(0.14)) : .none, in: .capsule)
            .contentShape(Capsule())
            .scaleEffect(isFocused ? 1.06 : 1)
            .animation(.easeOut(duration: 0.16), value: isFocused)
        }
    }
}

/// Offers its one subview no more than `width`. A horizontal scroll view offers unlimited
/// width, under which a one-line label would never shrink or truncate.
private struct WidthCap: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: min(proposal.width ?? .infinity, width), height: proposal.height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// The details page's buttons, in white glass in every look, never the accent: Play a pale pill
/// with its icon and a dark label, the rest clear round icons whose name shows under them while
/// they have focus. Focus turns either solid white, which glass never quite is over a bright
/// backdrop, and lifts it.
struct DetailsButtonStyle: ButtonStyle {
    enum Shape { case pill, round }

    var shape = Shape.round

    static let height: CGFloat = 72

    func makeBody(configuration: Configuration) -> some View {
        switch shape {
        case .pill: Pill(configuration: configuration)
        case .round: Round(configuration: configuration)
        }
    }

    /// As wide as its label, from 260 to 440 points.
    private struct Pill: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .labelStyle(PillLabel())
                .lineLimit(1)
                .padding(.horizontal, 34)
                .frame(minWidth: 260, maxWidth: 440, minHeight: DetailsButtonStyle.height)
                .fixedSize()
                .foregroundStyle(.black.opacity(isFocused ? 0.95 : 0.9))
                .controlFill(isFocused ? .solid(.white) : .glass(tint: .white.opacity(0.72)), in: .capsule)
                .contentShape(Capsule())
                .lift(isFocused, scale: 1.08, pressed: configuration.isPressed)
        }
    }

    private struct PillLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 12) {
                configuration.icon.font(.system(size: 22, weight: .semibold))
                configuration.title.font(.system(size: 28, weight: .semibold))
            }
        }
    }

    private struct Round: View {
        let configuration: Configuration
        @Environment(\.isFocused) private var isFocused

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 26, weight: .medium))
                .frame(width: DetailsButtonStyle.height, height: DetailsButtonStyle.height)
                .foregroundStyle(isFocused ? .black.opacity(0.92) : .white.opacity(0.92))
                .controlFill(isFocused ? .solid(.white) : .glass(tint: .white.opacity(0.12)), in: .circle)
                .overlay { Circle().strokeBorder(.white.opacity(isFocused ? 0 : 0.22), lineWidth: 1) }
                .contentShape(Circle())
                .lift(isFocused, scale: 1.1, pressed: configuration.isPressed)
                .overlay(alignment: .bottom) {
                    configuration.label
                        .labelStyle(.titleOnly)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                        .fixedSize()
                        // 10 points under the lifted circle, which grows 3.6 each way.
                        .alignmentGuide(.bottom) { $0[.top] - 14 }
                        .opacity(isFocused ? 1 : 0)
                        .animation(.easeOut(duration: 0.15), value: isFocused)
                        .accessibilityHidden(true)
                }
        }
    }
}

private extension View {
    func lift(_ isFocused: Bool, scale: CGFloat, pressed: Bool) -> some View {
        scaleEffect(isFocused ? (pressed ? 1.03 : scale) : 1)
            .animation(.easeOut(duration: 0.16), value: isFocused)
            .animation(.easeOut(duration: 0.1), value: pressed)
    }
}

/// Trailer, when one can play:the server's trailer file in the app's own player, else a web
/// trailer in its Apple TV app (YouTube, Vimeo) when that app is installed. Absent otherwise.
struct TrailerButton: View {
    let trailers: Trailers?
    let id: String
    var playFile: () -> Void = {}
    @State private var failedToOpen = false
    @Environment(\.openURL) private var openURL

    /// Caches `UIApplication.shared.canOpenURL` per URL scheme so SwiftUI body passes never
    /// issue repeated synchronous LaunchServices IPC calls on the main thread.
    @MainActor private static var schemeCache: [String: Bool] = [:]

    @MainActor
    private static func canOpen(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        if let cached = schemeCache[scheme] { return cached }
        let allowed = UIApplication.shared.canOpenURL(url)
        schemeCache[scheme] = allowed
        return allowed
    }

    var body: some View {
        // tvOS 27 deprecates canOpenURL in favour of trying the link, but trying cannot tell
        // whether to show the button at all, and it still answers for the schemes Info.plist lists.
        if let playback = trailers?.playback(canOpen: Self.canOpen) {
            Button {
                switch playback {
                case .server: playFile()
                case .app(let link): openURL(link) { failedToOpen = !$0 }
                }
            } label: {
                Label("Trailer", systemImage: "film")
            }
            .accessibilityIdentifier(id)
            .alert("The trailer didn't open", isPresented: $failedToOpen) {
                Button("OK") {}
            } message: {
                Text("Check that the YouTube or Vimeo app is installed and up to date.")
            }
        }
    }
}
