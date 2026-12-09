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
    /// Focus is inside a section's page rather than on the navigation.
    @FocusedValue(\.inSection) private var inSection
    @Environment(\.look) private var look
    @Environment(\.scenePhase) private var scenePhase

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
        .background(BackOpensHome(action: section == .home || inSection == true ? nil : { section = .home }))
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
                SettingsView().section()
            } label: {
                SectionLabel(title: "Settings", symbol: "gearshape", menu: menu)
            }
        }
    }
}

/// Back on the tab bar or the side menu of any section but Home opens Home, so only Back on
/// Home's leaves the app. tvOS hands Back on its navigation to the system, which goes to the
/// Apple TV's Home screen, so Back from a page went page, navigation, out of the app.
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
        /// view) or the side menu (drawn by the root controller), outside every section.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
            guard action != nil, let window, let root = window.rootViewController, root.presentedViewController == nil,
                  let focused = UIFocusSystem.focusSystem(for: window)?.focusedItem as? UIView else { return false }
            let owner = focused.owningController
            return owner is UITabBarController || owner === root
        }
    }
}

extension FocusedValues {
    @Entry var inSection: Bool?
}

private extension View {
    /// A section's page: says when focus is in it, and quickens the cross-fade between sections.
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
        static let duration: TimeInterval = 0.35
        private weak var original: UITabBarControllerDelegate?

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
            guard let old else { return }
            old.isUserInteractionEnabled = false
            context.containerView.addSubview(old)
            UIView.animate(withDuration: Self.duration, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                old.alpha = 0
            } completion: { _ in
                old.removeFromSuperview()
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
        .section()
    }

    /// Each page gets the action itself: under the side menu, tvOS gives pushed pages the
    /// tab's environment rather than this stack's, so an action set on the stack never reaches them.
    private func page(_ content: some View) -> some View {
        content.environment(\.showDetails, ShowDetailsAction { [$path] value in $path.wrappedValue.append(value) })
    }
}
