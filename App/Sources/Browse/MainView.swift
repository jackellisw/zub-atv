import SeerrKit
import SwiftUI
import ZenCore
import ZenLook

/// The signed-in app: Home, Discover (once Seerr is signed in), one section per library,
/// Search, and Settings, reached through the look's navigation. A top tab bar, or tvOS's side
/// menu: Back from a page opens it, Select on a section opens that section, Right goes back
/// into the page and closes it.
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
    @Environment(\.look) private var look

    var body: some View {
        @Bindable var playback = session.playback
        // tvOS cannot move a tab view's tabs between the bar and the side menu, so a change of
        // navigation draws a new tab view. Each section reopens at its root; the one shown stays.
        Group {
            switch look.navigation {
            case .tabBar: sections(menu: false)
            case .sideMenu: sections(menu: true).tabViewStyle(.sidebarAdaptable)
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

    /// The tabs. In the side menu each has an icon beside its name; the tab bar shows names alone.
    private func sections(menu: Bool) -> some View {
        TabView(selection: $section) {
            Tab(value: Section.home) {
                BrowseStack { HomeView() }
            } label: {
                SectionLabel(title: "Home", symbol: "house", menu: menu)
            }
            if session.seerr.client != nil {
                Tab(value: Section.discover) {
                    BrowseStack { DiscoverView() }
                } label: {
                    SectionLabel(title: "Discover", symbol: "sparkles", menu: menu)
                }
            }
            ForEach(session.libraries) { library in
                Tab(value: Section.library(library.id)) {
                    BrowseStack { LibraryView(library: library) }
                } label: {
                    SectionLabel(title: library.name, symbol: library.kind == .movies ? "film" : "tv", menu: menu)
                }
            }
            Tab(value: Section.search) {
                BrowseStack { SearchView(session: session) }
            } label: {
                SectionLabel(title: "Search", symbol: "magnifyingglass", menu: menu)
            }
            Tab(value: Section.settings) {
                SettingsView()
            } label: {
                SectionLabel(title: "Settings", symbol: "gearshape", menu: menu)
            }
        }
    }
}

private struct SectionLabel: View {
    let title: String
    let symbol: String
    let menu: Bool

    var body: some View {
        if menu {
            Label(title, systemImage: symbol)
        } else {
            Text(title)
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
            page(root)
                .navigationDestination(for: Library.self) { library in
                    page(LibraryGridView(library: library))
                }
                .navigationDestination(for: MediaItem.self) { item in
                    page(DetailsView(item: item, store: session.store))
                }
                .navigationDestination(for: DiscoverTitle.self) { title in
                    page(TitleRoute(title: title))
                }
                .navigationDestination(for: Person.self) { person in
                    page(PersonView(person: person))
                }
        }
    }

    /// Each page gets the action itself: under the side menu, tvOS gives pushed pages the
    /// tab's environment rather than this stack's, so an action set on the stack never reaches them.
    private func page(_ content: some View) -> some View {
        content.environment(\.showDetails, ShowDetailsAction { [$path] value in $path.wrappedValue.append(value) })
    }
}
