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
            .onAppear { if let selected { scroller.scrollTo(selected, anchor: .center) } }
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
    /// About a quarter of the screen: "Season 2: The Long Name of the Arc" fits whole.
    static let maxWidth: CGFloat = 520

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
            .font(.system(size: 26, weight: .semibold))
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .foregroundStyle(isFocused ? theme.onAccent : isSelected ? theme.text : theme.secondaryText)
            .background(Capsule().fill(isFocused ? theme.accent : isSelected ? theme.surface.opacity(1.6) : .clear))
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

/// Trailer, when one can play: the server's trailer file in the app's own player, else a web
/// trailer in its Apple TV app (YouTube, Vimeo) when that app is installed. Absent otherwise.
struct TrailerButton: View {
    let trailers: Trailers?
    let id: String
    var playFile: () -> Void = {}
    @State private var failedToOpen = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        // tvOS 27 deprecates canOpenURL in favour of trying the link, but trying cannot tell
        // whether to show the button at all, and it still answers for the schemes Info.plist lists.
        if let playback = trailers?.playback(canOpen: UIApplication.shared.canOpenURL) {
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
