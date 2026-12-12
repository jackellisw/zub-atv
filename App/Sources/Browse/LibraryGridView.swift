import SwiftUI
import ZenCache
import ZenCore
import ZenLook

/// Every movie or show in a library in the look's grid style, under a fixed header with the sort.
struct LibraryGridView: View {
    let library: Library

    @Environment(Session.self) private var session
    @Environment(\.showDetails) private var showDetails
    @Environment(\.theme) private var theme
    @Environment(\.look) private var look
    /// False in the Look editor's preview, which shows no rail.
    @Environment(\.isEnabled) private var isEnabled
    @State private var sort = LibrarySort.name
    @State private var items: [MediaItem] = []
    @State private var itemsVersion = 0

    var body: some View {
        let indexed = sort == .name && isEnabled
        VStack(alignment: .leading, spacing: 0) {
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
            // Up from any column reaches the sort.
            .focusSection()
            PosterGrid(
                items: items, itemsVersion: itemsVersion, artwork: session.artwork, look: GridLook(look, library: library),
                accessibilityID: "grid.\(library.name)", indexed: indexed
            ) { item in
                showDetails(item)
            }
            // Sorted by name, the A–Z rail takes the margin to the grid's right.
            .ignoresSafeArea(edges: indexed ? [.bottom, .trailing] : .bottom)
        }
        .task(id: sort) {
            let store = session.store
            let query = LibraryQuery.items(in: library, sortedBy: sort)
            // Fetch the full library off @MainActor so pushing the grid or switching sort never stalls the UI.
            let snapshot = await Task.detached(priority: .userInitiated) {
                try? store.snapshot(query)
            }.value
            guard !Task.isCancelled else { return }
            let initial = snapshot?.value ?? []
            items = initial
            itemsVersion &+= 1
            do {
                for try await value in store.observeChanges(to: query, initial: initial, since: snapshot?.revision ?? store.currentRevision) {
                    items = value
                    itemsVersion &+= 1
                }
            } catch {}
        }
    }
}
