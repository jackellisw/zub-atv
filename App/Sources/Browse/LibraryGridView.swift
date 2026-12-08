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
    @State private var sort = LibrarySort.name
    @State private var items: [MediaItem] = []

    var body: some View {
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
            PosterGrid(items: items, artwork: session.artwork, look: GridLook(look, library: library), accessibilityID: "grid.\(library.name)") { item in
                showDetails(item)
            }
            .ignoresSafeArea(edges: .bottom)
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
}
