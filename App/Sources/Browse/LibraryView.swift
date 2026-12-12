import SeerrKit
import SwiftUI
import ZenCache
import ZenCore
import ZenDiscover
import ZenLook

/// A movie or TV library's tab: its newest and part-watched titles, then TMDB's lists for its
/// media type through Seerr (trending, popular, popular on each streaming service), then the
/// way into every title in a grid, which also sits at the top right.
struct LibraryView: View {
    let library: Library

    @Environment(Session.self) private var session
    @Environment(\.theme) private var theme
    @State private var recentCards: [RecentlyAdded] = []
    @State private var resuming: [MediaItem] = []

    /// What the TMDB rows load for: the rows themselves, and the Seerr sign-in they load through.
    private struct Source: Hashable {
        var rows: [DiscoverRow]
        var session: SeerrSession?
    }

    var body: some View {
        let discover = session.discover
        let page = LibrarySection.page(for: library.kind, region: discover.region, discovers: session.seerr.client != nil)
        let rows = page.compactMap { if case .discover(let row) = $0 { row } else { nil } }
        ScrollView(.vertical) {
            // Non-lazy outer stack (like HomeView) so held Up/Down scrolling never stalls on placeholders.
            VStack(alignment: .leading, spacing: theme.rowSpacing) {
                HStack {
                    Text(library.name).font(.title3.bold())
                    Spacer()
                    AllTitlesLink(library: library)
                        .buttonStyle(CompactButtonStyle())
                        .accessibilityIdentifier("library.\(library.name).all")
                }
                // Up from any row reaches the button, wherever it sits along the row.
                .focusSection()
                ForEach(page, id: \.self) { section in
                    switch section {
                    case .recentlyAdded:
                        if !recentCards.isEmpty {
                            let title = section.title(in: library)
                            Shelf(title: title, id: "library.\(library.name).\(title)") {
                                ForEach(recentCards) { card in
                                    ItemCard(item: card.item, newEpisodes: card.newEpisodes)
                                }
                            } placeholder: {}
                        }
                    case .continueWatching:
                        if !resuming.isEmpty {
                            let title = section.title(in: library)
                            Shelf(title: title, id: "library.\(library.name).\(title)") {
                                ForEach(resuming) { ResumeCard(item: $0) }
                            } placeholder: {}
                        }
                    case .discover(let row):
                        let title = section.title(in: library)
                        // Each DiscoverRowView subscribes only to its own `DiscoverRowState`.
                        DiscoverRowView(row: row, state: discover.state(for: row), title: title, accessibilityID: "library.\(library.name).\(title)")
                    case .all:
                        AllTitlesLink(library: library)
                            .buttonStyle(AllTitlesCardStyle())
                            .accessibilityIdentifier("library.\(library.name).allRow")
                    }
                }
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .task(id: Source(rows: rows, session: session.seerr.client?.session)) {
            if !rows.isEmpty {
                // Prioritize the first 3 rows immediately, then stagger the remaining streaming-provider rows
                // so opening Movies/Shows doesn't stampede 8 concurrent Seerr requests & 40 image decodes.
                discover.load(Array(rows.prefix(3)), from: session.seerr)
                let rest = Array(rows.dropFirst(3))
                if !rest.isEmpty {
                    try? await Task.sleep(for: .milliseconds(250))
                    guard !Task.isCancelled else { return }
                    discover.load(rest, from: session.seerr)
                }
            }
        }
        .task(id: library) {
            await follow(.recentlyAdded(in: library.id, limit: 100)) { recentCards = RecentlyAdded.group($0, limit: 20) }
        }
        .task(id: library) {
            await follow(.continueWatching(in: library.id, limit: 20)) { resuming = $0 }
        }
    }

    /// Reads `query` off `@MainActor`, then observes subsequent changes without duplicating the initial fetch.
    private func follow(_ query: LibraryQuery<[MediaItem]>, _ update: ([MediaItem]) -> Void) async {
        let store = session.store
        let snapshot = await Task.detached(priority: .userInitiated) {
            try? store.snapshot(query)
        }.value
        guard !Task.isCancelled else { return }
        let initial = snapshot?.value ?? []
        update(initial)
        do {
            for try await value in store.observeChanges(to: query, initial: initial, since: snapshot?.revision ?? store.currentRevision) {
                update(value)
            }
        } catch {}
    }
}

extension LibrarySection {
    func title(in library: Library) -> String {
        switch self {
        case .recentlyAdded: "Recently Added"
        case .continueWatching: "Continue Watching"
        case .discover(.trending): "Trending"
        case .discover(.popular): "Popular"
        case .discover(let row): row.title
        case .all: "All \(library.name)"
        }
    }
}

/// Opens every title in the library in the grid, with the A–Z rail.
private struct AllTitlesLink: View {
    let library: Library

    var body: some View {
        NavigationLink(value: library) {
            Label(LibrarySection.all.title(in: library), systemImage: "square.grid.3x3.fill")
        }
    }
}

/// The last row: a wide card that says what is behind it.
private struct AllTitlesCardStyle: ButtonStyle {
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 34, weight: .semibold))
            .labelStyle(.titleAndIcon)
            .frame(maxWidth: .infinity, minHeight: 150)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.cornerRadius + 8, style: .continuous))
            .hoverEffect(.highlight)
            .padding(.vertical, 12)
    }
}
