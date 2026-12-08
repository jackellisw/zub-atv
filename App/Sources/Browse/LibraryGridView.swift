import SwiftUI
import ZenCache
import ZenCore

/// Every movie or show in a library as a poster grid.
struct LibraryGridView: View {
    let library: Library

    @Environment(Session.self) private var session
    @Environment(\.displayScale) private var scale
    @Environment(\.theme) private var theme
    @State private var sort = LibrarySort.name
    @State private var items: [MediaItem] = []

    private static let columns = 6
    private static let cardWidth: CGFloat = 240
    /// Rows of artwork to start loading below the last row on screen.
    private static let prefetchRows = 3

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text(library.name).font(.title3.bold())
                    Text("\(items.count)")
                        .foregroundStyle(theme.secondaryText)
                        .accessibilityIdentifier("grid.count")
                    Spacer()
                    Picker("Sort", selection: $sort) {
                        Text("Name").tag(LibrarySort.name)
                        Text("Date Added").tag(LibrarySort.dateAdded)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 460)
                    .accessibilityIdentifier("grid.sort")
                }
                LazyVGrid(
                    columns: Array(repeating: GridItem(.fixed(Self.cardWidth), spacing: 56), count: Self.columns),
                    alignment: .leading,
                    spacing: 40
                ) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        PosterCard(item: item, width: Self.cardWidth)
                            .onAppear { if index % Self.columns == 0 { prefetch(after: index) } }
                    }
                }
                // Full width, so Down from the sort control lands in the grid even
                // when no poster sits right under it.
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()
                .accessibilityIdentifier("grid.\(library.name)")
            }
            .padding(.bottom, 60)
        }
        .scrollClipDisabled()
        .onScrollPhaseChange { _, phase in
            FrameMonitor.shared?.scrolling = phase != .idle
        }
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, y in
            FrameMonitor.shared?.scrolled(to: y)
        }
        .task(id: sort) {
            let query = LibraryQuery.items(in: library, sortedBy: sort)
            items = (try? session.store.fetch(query)) ?? []
            do {
                for try await value in session.store.observe(query) where value != items {
                    items = value
                }
            } catch {}
        }
    }

    /// Starts decoding the posters of the rows below the one that just appeared.
    private func prefetch(after index: Int) {
        let start = index + Self.columns
        let end = min(items.count, start + Self.columns * Self.prefetchRows)
        guard start < end else { return }
        session.artwork.prefetch(items[start..<end].compactMap(\.posterRef), width: Int(Self.cardWidth * scale))
    }
}
