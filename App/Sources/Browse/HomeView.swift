import SwiftUI
import ZenCache
import ZenCore

struct HomeView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme

    var body: some View {
        let home = session.home
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 44) {
                ForEach(home.rows) { row in
                    if let items = home.items[row], !items.isEmpty {
                        HomeRowView(row: row, items: items)
                    }
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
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

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(row.title)
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(theme.secondaryText)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 44) {
                    ForEach(items) { item in
                        switch row.cardStyle {
                        case .landscape: LandscapeCard(item: item)
                        case .poster: PosterCard(item: item, width: 200)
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
