import SeerrKit
import SwiftUI
import ZenDiscover
import ZenLook

/// TMDB's trending, popular and upcoming titles through Seerr, each row fetched a page at
/// a time as focus nears its end. Titles the server has wear "In Library" and open the
/// server's details page.
struct DiscoverView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme

    var body: some View {
        let discover = session.discover
        ScrollView(.vertical) {
            // Non-lazy outer stack (like HomeView) so held Up/Down scrolling never stalls on placeholders.
            VStack(alignment: .leading, spacing: theme.rowSpacing) {
                ForEach(DiscoverModel.rows, id: \.self) { row in
                    DiscoverRowView(row: row, state: discover.state(for: row), title: row.title, accessibilityID: "discover.\(row.title)")
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .overlay {
            if DiscoverModel.rows.allSatisfy({ discover.state(for: $0).pages.titles.isEmpty }) {
                VStack(spacing: 20) {
                    if let failure = discover.failure {
                        Text("Couldn't load Discover").font(.headline)
                        Text(failure).foregroundStyle(theme.secondaryText)
                        Button("Try Again") { discover.load(from: session.seerr) }.buttonStyle(CompactButtonStyle())
                    } else {
                        ProgressView()
                    }
                }
            }
        }
        .task(id: session.seerr.client?.session) { discover.load(from: session.seerr) }
    }
}

/// One TMDB row of cards, which asks for its next page as focus nears its end. A ranked row in
/// a look that numbers them shows its first ten beside their ranks instead.
struct DiscoverRowView: View {
    let row: DiscoverRow
    let state: DiscoverRowState
    let title: String
    let accessibilityID: String
    @Environment(Session.self) private var session
    @Environment(\.look) private var look
    @Environment(\.displayScale) private var scale

    var body: some View {
        let titles = state.pages.titles
        let onServer = session.discover.onServer
        if !titles.isEmpty {
            CardRow(title: title, id: accessibilityID) {
                if row.kind == .ranked, look.cards.numbersRanked {
                    let style = CardStyle(look, .ranked)
                    let height = style.height
                    ForEach(Array(titles.prefix(10).enumerated()), id: \.element.id) { index, title in
                        HStack(alignment: .bottom, spacing: -height * 0.1) {
                            RankNumber(rank: index + 1, height: height)
                            TMDBCard(title: title, badge: TitleBadge(title, onServer: onServer), kind: .ranked)
                        }
                        .onAppear { prefetch(titles: titles, after: index, style: style) }
                    }
                } else {
                    let style = CardStyle(look, row.kind)
                    ForEach(Array(titles.enumerated()), id: \.element.id) { index, title in
                        TMDBCard(title: title, badge: TitleBadge(title, onServer: onServer), kind: row.kind)
                            .onAppear {
                                prefetch(titles: titles, after: index, style: style)
                                // Ask for the next page while a few cards are still to come.
                                if index >= titles.count - 6 {
                                    Task { await session.discover.loadMore(row, from: session.seerr) }
                                }
                            }
                    }
                }
            }
        }
    }

    private func prefetch(titles: [DiscoverTitle], after index: Int, style: CardStyle) {
        let width = style.pixelWidth(scale)
        let upper = min(titles.count, index + 5)
        guard index + 1 < upper else { return }
        for i in (index + 1)..<upper {
            let item = titles[i]
            let image = style.shape == .poster ? item.poster : item.backdrop ?? item.poster
            guard let url = image?.url(width: width),
                  RemoteImageCache.shared.cached(url, width: width) == nil else { continue }
            Task { _ = await RemoteImageCache.shared.image(url, width: width, priority: .prefetch) }
        }
    }
}

extension DiscoverRow {
    /// Trending is a ranking; the other lists are titles.
    var kind: RowKind {
        if case .trending = self { .ranked } else { .titles }
    }
}
