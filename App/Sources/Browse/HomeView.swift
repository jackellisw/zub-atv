import SwiftUI
import ZenCache
import ZenCore
import ZenLook

struct HomeView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look
    @State private var focusedArtwork = FocusedArtwork()
    /// The space above Home's first row at rest, where the tab bar sits.
    @State private var topInset: CGFloat = 0

    var body: some View {
        let home = session.home
        let followsFocus = look.background == .focusedBackdrop
        // The banner hides itself while it has no titles.
        let rows = home.rows(in: look.home).filter { $0 == .hero || !(home.items[$0] ?? []).isEmpty }
        ScrollViewReader { scroller in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 44) {
                    ForEach(rows) { row in
                        if row == .hero {
                            // Leading Home, the banner reaches up under the tab bar, and taking focus
                            // brings Home back to the top, where the tab bar shows again.
                            let leads = row == rows.first
                            HeroBanner(reach: leads ? topInset : 0) {
                                if leads { withAnimation { scroller.scrollTo(row, anchor: .top) } }
                            }
                        } else {
                            HomeRowView(row: row, items: home.items[row] ?? [])
                        }
                    }
                }
                .padding(.bottom, 60)
            }
            .scrollClipDisabled()
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, inset in topInset = inset }
        }
        .background {
            if followsFocus { FocusedBackdropView(artwork: focusedArtwork) }
        }
        .onChange(of: followsFocus, initial: true) {
            // Until a card takes focus, the backdrop follows the first card on Home.
            if followsFocus, focusedArtwork.ref == nil {
                focusedArtwork.ref = rows.lazy.compactMap { home.items[$0]?.first?.backdropRef }.first
            }
        }
        .environment(\.focusedArtwork, followsFocus ? focusedArtwork : nil)
        .overlay {
            if home.isEmpty { emptyState }
        }
        .onChange(of: home.isEmpty, initial: true) { _, isEmpty in
            if !isEmpty { LaunchClock.reach("home-ready", afterCommit: true) }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 24) {
            switch session.syncState {
            case .syncing(let progress):
                ProgressView()
                Text("Getting your library ready…").font(.headline)
                if progress.itemsSynced > 0 {
                    Text("\(progress.itemsSynced) items so far").foregroundStyle(theme.secondaryText)
                }
            case .failed(let error):
                Text("Couldn't load your library").font(.headline)
                Text(Format.error(error)).foregroundStyle(theme.secondaryText)
                Button("Try Again") { session.refresh() }.buttonStyle(CompactButtonStyle())
            case .idle:
                Text("Nothing here yet").font(.headline)
                Text("Your libraries on \(session.account.serverName) are empty.").foregroundStyle(theme.secondaryText)
            }
        }
    }
}

private struct HomeRowView: View {
    let row: HomeRow
    let items: [MediaItem]
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(row.title)
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(theme.secondaryText)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 44) {
                    switch row {
                    case .recentlyAdded:
                        ForEach(RecentlyAdded.group(items, limit: 20)) { card in
                            PosterCard(item: card.item, width: look.posterSize.homePosterWidth, newEpisodes: card.newEpisodes)
                        }
                    case .continueWatching, .nextUp:
                        ForEach(items) { LandscapeCard(item: $0, width: look.posterSize.homeLandscapeWidth) }
                    case .library:
                        ForEach(items) { PosterCard(item: $0, width: look.posterSize.homePosterWidth) }
                    case .hero:
                        // HeroBanner draws the banner; it has no cards.
                        EmptyView()
                    }
                }
                .padding(.vertical, 28)
            }
            .scrollClipDisabled()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.\(row.title)")
    }
}
