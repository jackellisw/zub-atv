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
        let rows = home.rows(in: look.home)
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
                            // Each row observes only its own `HomeRowState` so updating Next Up
                            // never re-evaluates Continue Watching, Recently Added, or HeroBanner.
                            HomeRowView(row: row, state: home.state(for: row))
                        }
                    }
                }
                .padding(.bottom, 60)
            }
            .scrollClipDisabled()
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
                focusedArtwork.ref = rows.lazy.compactMap { home.state(for: $0).items.first?.backdropRef }.first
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
    let state: HomeRowState
    @Environment(Session.self) private var session
    @Environment(\.displayScale) private var scale
    @Environment(\.look) private var look

    var body: some View {
        let items = state.items
        if !items.isEmpty {
            CardRow(title: row.title, id: "home.\(row.title)") {
                switch row {
                case .recentlyAdded:
                    let cards = state.recentlyAddedCards
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                        ItemCard(item: card.item, newEpisodes: card.newEpisodes)
                            .onAppear { prefetch(cards: cards, after: index) }
                    }
                case .continueWatching, .nextUp:
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ResumeCard(item: item)
                            .onAppear { prefetch(items: items, after: index, kind: .resume) }
                    }
                case .library:
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ItemCard(item: item)
                            .onAppear { prefetch(items: items, after: index, kind: .titles) }
                    }
                case .hero:
                    // HeroBanner draws the banner; it has no cards.
                    EmptyView()
                }
            }
        }
    }

    private func prefetch(cards: [RecentlyAdded], after index: Int) {
        let style = CardStyle(look, .titles)
        let width = style.pixelWidth(scale)
        let artwork = session.artwork
        let upper = min(cards.count, index + 5)
        guard index + 1 < upper else { return }
        for i in (index + 1)..<upper {
            let item = cards[i].item
            guard let ref = style.shape == .poster ? item.posterRef : item.landscapeRef,
                  artwork.cachedImage(ref, width: width) == nil else { continue }
            Task { _ = try? await artwork.image(ref, width: width, priority: .prefetch) }
        }
    }

    private func prefetch(items: [MediaItem], after index: Int, kind: RowKind) {
        let style = CardStyle(look, kind)
        let width = style.pixelWidth(scale)
        let artwork = session.artwork
        let upper = min(items.count, index + 5)
        guard index + 1 < upper else { return }
        for i in (index + 1)..<upper {
            let item = items[i]
            let ref = (kind == .resume || style.shape == .landscape) ? item.landscapeRef : item.posterRef
            guard let ref, artwork.cachedImage(ref, width: width) == nil else { continue }
            Task { _ = try? await artwork.image(ref, width: width, priority: .prefetch) }
        }
    }
}
