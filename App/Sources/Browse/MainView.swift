import SeerrKit
import SwiftUI
import ZenCore

/// The signed-in app: a top tab bar with Home, Discover (once Seerr is signed in), one tab
/// per library, Search, and Settings.
struct MainView: View {
    let session: Session

    private enum Section: Hashable {
        case home
        case discover
        case library(ItemID)
        case search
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
            if session.seerr.client != nil {
                Tab(value: Section.discover) {
                    BrowseStack { DiscoverView() }
                } label: {
                    Text("Discover")
                }
            }
            ForEach(session.libraries) { library in
                Tab(value: Section.library(library.id)) {
                    BrowseStack { LibraryView(library: library) }
                } label: {
                    Text(library.name)
                }
            }
            Tab(value: Section.search) {
                BrowseStack { SearchView(session: session) }
            } label: {
                Text("Search")
            }
            Tab(value: Section.settings) {
                SettingsView()
            } label: {
                Text("Settings")
            }
        }
        .environment(session)
        .onChange(of: session.seerr.client == nil) { _, signedOut in
            // The Seerr sign-in ended while Discover was open.
            if signedOut, section == .discover { section = .home }
        }
        .onChange(of: session.seerr.client?.session) {
            // Signed in or out of Seerr: trending titles, or the library's newest.
            Task { await session.hero.refresh(from: session.seerr) }
        }
        .fullScreenCover(item: $playback.request) { request in
            PlaybackView(request: request, coordinator: session.playback)
        }
    }
}

/// A tab's navigation: a library pushes its full grid, items their details page, TMDB titles
/// their title page, people the titles they are in.
private struct BrowseStack<Root: View>: View {
    @ViewBuilder var root: Root
    @Environment(Session.self) private var session
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            root
                .navigationDestination(for: Library.self) { library in
                    LibraryGridView(library: library)
                }
                .navigationDestination(for: MediaItem.self) { item in
                    DetailsView(item: item, store: session.store)
                }
                .navigationDestination(for: DiscoverTitle.self) { title in
                    TitleRoute(title: title)
                }
                .navigationDestination(for: Person.self) { person in
                    PersonView(person: person)
                }
        }
        .environment(\.showDetails, ShowDetailsAction { [$path] value in $path.wrappedValue.append(value) })
    }
}
