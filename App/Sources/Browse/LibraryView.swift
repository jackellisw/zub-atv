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
    @Environment(\.look) private var look
    @State private var recent: [MediaItem] = []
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
        let filled = Set([LibrarySection.recentlyAdded, .continueWatching].filter { !items($0).isEmpty })
        let shown = LibrarySection.shown(page, filled: filled, titles: discover.pages.mapValues(\.titles))
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: theme.rowSpacing) {
                HStack {
                    // The side menu's pill already names the section.
                    if look.navigation == .tabBar {
                        Text(library.name).font(.title3.bold())
                    }
                    Spacer()
                    AllTitlesLink(library: library)
                        .buttonStyle(CompactButtonStyle())
                        .accessibilityIdentifier("library.\(library.name).all")
                }
                // Up from any row reaches the button, wherever it sits along the row.
                .focusSection()
                ForEach(shown, id: \.self) { section in
                    switch section {
                    case .recentlyAdded:
                        let title = section.title(in: library)
                        Shelf(title: title, id: "library.\(library.name).\(title)") {
                            ForEach(RecentlyAdded.group(recent, limit: 20)) { card in
                                ItemCard(item: card.item, newEpisodes: card.newEpisodes)
                            }
                        } placeholder: {}
                    case .continueWatching:
                        let title = section.title(in: library)
                        Shelf(title: title, id: "library.\(library.name).\(title)") {
                            ForEach(resuming) { ResumeCard(item: $0) }
                        } placeholder: {}
                    case .discover(let row):
                        let title = section.title(in: library)
                        DiscoverRowView(row: row, title: title, accessibilityID: "library.\(library.name).\(title)")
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
        .backReachesSideMenu()
        .task(id: Source(rows: rows, session: session.seerr.client?.session)) {
            if !rows.isEmpty { discover.load(rows, from: session.seerr) }
        }
        .task(id: library) {
            await follow(.recentlyAdded(in: library.id, limit: 100)) { recent = $0 }
        }
        .task(id: library) {
            await follow(.continueWatching(in: library.id, limit: 20)) { resuming = $0 }
        }
    }

    private func items(_ section: LibrarySection) -> [MediaItem] {
        switch section {
        case .recentlyAdded: recent
        case .continueWatching: resuming
        case .discover, .all: []
        }
    }

    /// Reads `query` now, then each time the cache changes it.
    private func follow(_ query: LibraryQuery<[MediaItem]>, _ update: ([MediaItem]) -> Void) async {
        update((try? session.store.fetch(query)) ?? [])
        do {
            for try await value in session.store.observe(query) { update(value) }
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
