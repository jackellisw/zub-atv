import SeerrKit
import SwiftUI
import ZenCore
import ZenLook

/// The signed-in app under one top bar in every look, laid out like Netflix's: Search, Home,
/// Discover (once Seerr is signed in), the libraries the person shows there, and Settings, the
/// selected one in a soft pill. Anime libraries start out of the bar (`TopBarLibraries`).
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
    /// The Settings pages open, kept like every other section's stack.
    @State private var settingsPath: [SettingsRoute] = []
    @Environment(TopBarLibraries.self) private var topBar
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var playback = session.playback
        sections
            .environment(session)
            // Isolated into its own leaf view so `@FocusedValue(\.inSection)` changes on every
            // tab-bar <-> content focus move never re-evaluate `MainView` or its `TabView`.
            .background(BackOpensHomeBridge(isHome: section == .home) { section = .home })
            .onChange(of: session.seerr.client == nil) { _, signedOut in
                // The Seerr sign-in ended while Discover was open.
                if signedOut, section == .discover { section = .home }
            }
            .onChange(of: session.seerr.client?.session) {
                // Signed in or out of Seerr: trending titles, or the library's newest.
                Task { await session.hero.refresh(from: session.seerr, region: session.discover.region) }
            }
            .onChange(of: scenePhase) { _, phase in
                // A trailer opening YouTube, say, or the Home button.
                if phase != .active { session.themes.silence() }
            }
            .fullScreenCover(item: $playback.request) { request in
                PlaybackView(request: request, coordinator: session.playback)
            }
    }

    /// The tabs: Search and Settings as icons at either end, the sections between them by name.
    private var sections: some View {
        TabView(selection: $section) {
            Tab(value: Section.search) {
                BrowseStack { SearchView(session: session) }
            } label: {
                Label("Search", systemImage: "magnifyingglass").labelStyle(.iconOnly)
            }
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
            ForEach(session.libraries.filter(topBar.isShown)) { library in
                Tab(value: Section.library(library.id)) {
                    BrowseStack { LibraryView(library: library) }
                } label: {
                    Text(library.name)
                }
            }
            Tab(value: Section.settings) {
                SettingsView(path: $settingsPath).section()
            } label: {
                Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
            }
        }
    }
}

/// Isolates `@FocusedValue(\.inSection)` so focus hops between the tab bar and tab content
/// only update `BackOpensHome` without invalidating `MainView`.
private struct BackOpensHomeBridge: View {
    let isHome: Bool
    let goHome: () -> Void
    @FocusedValue(\.inSection) private var inSection

    var body: some View {
        BackOpensHome(action: isHome || inSection == true ? nil : goHome)
    }
}

/// Back on the tab bar of any section but Home opens Home, so only Back on Home's leaves the app.
/// tvOS hands Back on the tab bar to the system, which goes to the Apple TV's Home screen, so
/// Back from a page went page, tab bar, out of the app.
private struct BackOpensHome: UIViewRepresentable {
    let action: (() -> Void)?

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ view: Anchor, context: Context) {
        view.action = action
    }

    /// Puts a Back recognizer on the window, which every press passes through.
    final class Anchor: UIView, UIGestureRecognizerDelegate {
        var action: (() -> Void)?
        private lazy var back: UITapGestureRecognizer = {
            let back = UITapGestureRecognizer(target: self, action: #selector(goHome))
            back.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
            back.delegate = self
            return back
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            back.view?.removeGestureRecognizer(back)
            window?.addGestureRecognizer(back)
        }

        @objc private func goHome() {
            action?()
        }

        /// Only Back with nothing presented and focus on the tab bar (the tab controller's own
        /// view), outside every section.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
            guard action != nil, let window, let root = window.rootViewController, root.presentedViewController == nil,
                  let focused = UIFocusSystem.focusSystem(for: window)?.focusedItem as? UIView else { return false }
            return focused.owningController is UITabBarController
        }
    }
}

extension FocusedValues {
    @Entry var inSection: Bool?
}

private extension View {
    /// A section's page: says when focus is in it, quickens the cross-fade between sections, and
    /// puts the marks at either end of the tab bar.
    func section() -> some View {
        focusedValue(\.inSection, true).background(QuickTabFade())
    }
}

/// tvOS cross-fades between tab bar sections for most of a second, which reads as sluggish while
/// focus runs along the tab bar. UIKit asks the tab controller's delegate for the transition;
/// SwiftUI's own delegate stays in place for everything else.
private struct QuickTabFade: UIViewRepresentable {
    func makeUIView(context: Context) -> Hook { Hook() }
    func updateUIView(_ view: Hook, context: Context) {}

    final class Hook: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let tabs = owningController?.tabBarController, !(tabs.delegate is Fade) else { return }
            tabs.delegate = Fade(wrapping: tabs.delegate, of: tabs)
        }
    }

    /// Stands in as the tab controller's delegate, answers for the transition and hands every
    /// other call to the delegate it replaced.
    final class Fade: NSObject, UITabBarControllerDelegate, UIViewControllerAnimatedTransitioning {
        /// How long the old page takes to fade out.
        static let duration: TimeInterval = 0.25
        private weak var original: UITabBarControllerDelegate?
        private weak var activeOverlay: UIView?

        init(wrapping original: UITabBarControllerDelegate?, of tabs: UITabBarController) {
            self.original = original
            super.init()
            // The tab controller holds its delegate weakly.
            objc_setAssociatedObject(tabs, &Fade.key, self, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }

        nonisolated(unsafe) private static var key = 0

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || original?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            original?.responds(to: selector) == true ? original : nil
        }

        func tabBarController(_ tabs: UITabBarController, animationControllerForTransitionFrom from: UIViewController,
                              to: UIViewController) -> UIViewControllerAnimatedTransitioning? {
            self
        }

        /// The switch itself ends at once, since UIKit ignores the remote until it does; a picture
        /// of the old page then fades out over the new one.
        func transitionDuration(using context: UIViewControllerContextTransitioning?) -> TimeInterval { 0 }

        func animateTransition(using context: UIViewControllerContextTransitioning) {
            guard let to = context.view(forKey: .to), let toController = context.viewController(forKey: .to) else {
                return context.completeTransition(true)
            }
            let old = context.view(forKey: .from)?.snapshotView(afterScreenUpdates: false)
            to.frame = context.finalFrame(for: toController)
            context.containerView.addSubview(to)
            context.completeTransition(true)
            // Drop any previous fade snapshot immediately so fast tab swiping never stacks
            // multiple full-screen 4K alpha-blended snapshots.
            activeOverlay?.removeFromSuperview()
            activeOverlay = nil
            guard let old else { return }
            old.isUserInteractionEnabled = false
            context.containerView.addSubview(old)
            activeOverlay = old
            UIView.animate(withDuration: Self.duration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                old.alpha = 0
            } completion: { [weak self] _ in
                old.removeFromSuperview()
                if self?.activeOverlay === old { self?.activeOverlay = nil }
            }
        }
    }
}

private extension UIView {
    /// The view controller whose view this view is in.
    var owningController: UIViewController? {
        sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
    }
}


@Observable @MainActor
private final class StackNavigator {
    var path = NavigationPath()
    @ObservationIgnored lazy var showDetails = ShowDetailsAction { [weak self] value in
        self?.path.append(value)
    }
}

/// A tab's navigation: a library pushes its full grid, items their details page, TMDB titles
/// their title page, people the titles they are in.
private struct BrowseStack<Root: View>: View {
    @ViewBuilder var root: Root
    @Environment(Session.self) private var session
    @State private var navigator = StackNavigator()

    var body: some View {
        NavigationStack(path: $navigator.path) {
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
        .section()
    }

    /// Each page gets the stable action itself, so it reaches pages pushed onto the stack
    /// without invalidating descendant environments on every stack change.
    private func page(_ content: some View) -> some View {
        content.environment(\.showDetails, navigator.showDetails)
    }
}
