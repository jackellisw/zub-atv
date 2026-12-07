import SwiftUI
import ZenCore

/// The signed-in app: a top tab bar with Home, one tab per library, and Settings.
struct MainView: View {
    let session: Session

    private enum Section: Hashable {
        case home
        case library(ItemID)
        case settings
    }

    @State private var section = Section.home

    var body: some View {
        @Bindable var playback = session.playback
        TabView(selection: $section) {
            Tab(value: Section.home) {
                BrowseStack { HomeView() }
            } label: {
                Text("Home")
            }
            ForEach(session.libraries) { library in
                Tab(value: Section.library(library.id)) {
                    BrowseStack { LibraryGridView(library: library) }
                } label: {
                    Text(library.name)
                }
            }
            Tab(value: Section.settings) {
                SettingsView()
            } label: {
                Text("Settings")
            }
        }
        .environment(session)
        .fullScreenCover(item: $playback.request) { request in
            PlaybackPlaceholder(request: request) { session.playback.stop() }
        }
    }
}

/// A tab's navigation: items push their details page.
private struct BrowseStack<Root: View>: View {
    @ViewBuilder var root: Root
    @Environment(Session.self) private var session
    @State private var path: [MediaItem] = []

    var body: some View {
        NavigationStack(path: $path) {
            root.navigationDestination(for: MediaItem.self) { item in
                DetailsView(item: item, store: session.store)
            }
        }
        .environment(\.showDetails, ShowDetailsAction { [$path] item in $path.wrappedValue.append(item) })
    }
}
