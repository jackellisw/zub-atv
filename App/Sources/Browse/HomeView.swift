import SwiftUI
import ZenCache
import ZenCore
import ZenLook

struct HomeView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look
    @State private var focusedArtwork = FocusedArtwork()

    var body: some View {
        let home = session.home
        let followsFocus = look.background == .focusedBackdrop
        let rows = home.rows(in: look.home).filter { !(home.items[$0] ?? []).isEmpty }
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 44) {
                ForEach(rows) { row in
                    HomeRowView(row: row, items: home.items[row] ?? [])
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .background {
            if followsFocus { FocusedBackdropView(artwork: focusedArtwork) }
        }
        .onChange(of: followsFocus, initial: true) {
            // Until a card takes focus, the backdrop follows the first card on Home.
            if followsFocus, focusedArtwork.ref == nil {
                focusedArtwork.ref = rows.first.flatMap { home.items[$0]?.first?.backdropRef }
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
                    if row == .recentlyAdded {
                        ForEach(RecentlyAdded.group(items, limit: 20)) { card in
                            PosterCard(item: card.item, width: look.posterSize.homePosterWidth, newEpisodes: card.newEpisodes)
                        }
                    } else {
                        ForEach(items) { item in
                            switch row.cardStyle {
                            case .landscape: LandscapeCard(item: item, width: look.posterSize.homeLandscapeWidth)
                            case .poster: PosterCard(item: item, width: look.posterSize.homePosterWidth)
                            }
                        }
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
