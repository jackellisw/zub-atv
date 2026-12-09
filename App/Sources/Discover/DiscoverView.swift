import SeerrKit
import SwiftUI
import ZenDiscover

/// TMDB's trending, popular and upcoming titles through Seerr, each row fetched a page at
/// a time as focus nears its end. Titles the server has wear "In Library" and open the
/// server's details page.
struct DiscoverView: View {
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme

    var body: some View {
        let discover = session.discover
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 44) {
                ForEach(DiscoverModel.rows, id: \.self) { row in
                    DiscoverRowView(row: row, title: row.title, accessibilityID: "discover.\(row.title)")
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .overlay {
            if DiscoverModel.rows.allSatisfy({ discover.pages[$0]?.titles.isEmpty ?? true }) {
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

/// One TMDB row of posters, which asks for its next page as focus nears its end.
struct DiscoverRowView: View {
    let row: DiscoverRow
    let title: String
    let accessibilityID: String
    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme

    var body: some View {
        let titles = session.discover.pages[row]?.titles ?? []
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 44) {
                        ForEach(Array(titles.enumerated()), id: \.element.id) { index, title in
                            TMDBPosterCard(title: title, badge: TitleBadge(title, onServer: session.discover.onServer))
                                .onAppear {
                                    // Ask for the next page while a few posters are still to come.
                                    if index >= titles.count - 6 {
                                        Task { await session.discover.loadMore(row, from: session.seerr) }
                                    }
                                }
                        }
                    }
                    .padding(.vertical, 28)
                }
                .scrollClipDisabled()
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(accessibilityID)
        }
    }
}
