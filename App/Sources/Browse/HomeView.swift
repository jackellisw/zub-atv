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
                // Not lazy: a lazy stack stands in for rows it has let go with placeholders, and
                // moves focus itself once it builds the row, which ends a held Up partway. Home
                // has a handful of rows, and each row's cards stay lazy.
                VStack(alignment: .leading, spacing: theme.rowSpacing) {
                    ForEach(rows) { row in
                        if row == .hero {
                            // Leading Home, the banner reaches up under the tab bar, and taking focus
                            // brings Home back to the top, where the tab bar shows again.
                            let leads = row == rows.first
                            HeroBanner(reach: leads ? topInset : 0) {
                                if leads { withAnimation { scroller.scrollTo(row, anchor: .top) } }
                            }
                        } else {
                            HomeRowView(
                                row: row,
                                items: home.items[row] ?? [],
                                recentlyAdded: row == .recentlyAdded ? home.recentlyAddedCards : []
                            )
                        }
                    }
                }
                .padding(.bottom, 60)
            }
            .scrollClipDisabled()
            .backReachesSideMenu()
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, inset in
                if topInset != inset { topInset = inset }
            }
        }
        .background {
            if followsFocus {
                FocusedBackdropView(artwork: focusedArtwork)
            } else if rows.contains(.hero) {
                // Reads the banner's title itself, so a new title redraws the glass and nothing else.
                HeroGlass()
            }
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
    let recentlyAdded: [RecentlyAdded]

    var body: some View {
        CardRow(title: row.title, id: "home.\(row.title)") {
            switch row {
            case .recentlyAdded:
                ForEach(recentlyAdded) { card in
                    ItemCard(item: card.item, newEpisodes: card.newEpisodes)
                }
            case .continueWatching, .nextUp:
                ForEach(items) { ResumeCard(item: $0) }
            case .library:
                ForEach(items) { ItemCard(item: $0) }
            case .hero:
                // HeroBanner draws the banner; it has no cards.
                EmptyView()
            }
        }
    }
}
