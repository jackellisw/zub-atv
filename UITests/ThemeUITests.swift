import XCTest

/// The service-style presets against the local Jellyfin (up.sh) and Seerr (seerr-up.sh): each
/// applied from Settings → Look and photographed on Home, a library page, the full grid and a
/// details page; and the side menu reaching every section, with Back returning to it.
/// Each test starts signed in with the look reset (`-reset`).
@MainActor
final class ThemeUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!

    /// Preset name, and the prefix its screenshots take.
    private static let styles = [
        ("Netflix Style", "netflix"), ("Apple TV Style", "appletv"), ("Max Style", "max"), ("Paramount+ Style", "paramount"),
    ]

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        app.launchArguments = ["-reset"]
    }

    /// Each style in turn, alternating between the tab bar and the side menu: Home, the Movies
    /// page on its Trending row, the full Movies grid and a movie's details page. Seerr fills
    /// the Trending rows that Netflix Style numbers; without it the test skips.
    func testServiceStyles() async throws {
        _ = try await SeerrTestServer.ready()
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        signInToSeerr()

        for (preset, name) in Self.styles {
            apply(preset)
            let sideMenu = preset == "Netflix Style" || preset == "Max Style"
            XCTAssert(waitUntil(self.sidebar.exists == sideMenu, timeout: 5), "\(preset) should use \(sideMenu ? "the side menu" : "the tab bar")")

            open("Home", showing: app.buttons["home.hero"])
            settle(3)
            snapshot("\(name)-home")
            // Home's rows, with the look's cards and focus effect; Back from here reaches the menu.
            enter(homeRow("Recently Added", in: app))
            settle(2)
            snapshot("\(name)-home-rows")
            if sideMenu {
                showMenu()
                settle()
                snapshot("\(name)-menu")
                remote.press(.right)
                XCTAssert(waitUntil(self.focusIsInPage, timeout: 5), "Right should leave the side menu for the page")
            }

            open("Movies", showing: app.buttons["library.Movies.all"])
            enter(pageRow("library.Movies.Trending"))
            toSecondCard()
            settle(3)
            snapshot("\(name)-library")

            let grid = openAll()
            focus(grid.cells["Test Pattern"], in: app)
            settle()
            snapshot("\(name)-grid")
            remote.press(.select)
            openedDetails("Test Pattern")
            settle(2)
            snapshot("\(name)-details")
            remote.press(.menu)
            XCTAssert(waitUntil(grid.cells["Test Pattern"].hasFocus), "Menu did not return to the grid")
        }
    }

    /// Netflix Style's side menu opens every section, Discover included once Seerr is signed in;
    /// Right closes it into the page, and Back from deep in a page comes back to it. Signed out
    /// of Seerr, the billboard shows the library's newest titles, so it offers Play.
    func testSideMenuReachesEverySection() async throws {
        _ = try await SeerrTestServer.ready()
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        apply("Netflix Style")
        XCTAssert(waitUntil(self.sidebar.exists, timeout: 5), "Netflix Style should show the side menu")
        XCTAssertFalse(app.tabBars.firstMatch.exists, "the tab bar should be gone")

        open("Home", showing: app.buttons["home.hero"])
        let play = app.buttons["home.hero.play"]
        XCTAssert(play.appears(within: 5), "the billboard should offer Play for a title the server has")
        focus(play, in: app)
        settle(2)
        snapshot("netflix-billboard-play")

        signInToSeerr()
        XCTAssert(menuItem("Discover").appears(within: 10), "no Discover in the side menu after the Seerr sign-in")
        let sections: [(String, XCUIElement)] = [
            ("Home", app.buttons["home.hero"]),
            ("Discover", app.otherElements["discover.Trending"]),
            ("Movies", app.buttons["library.Movies.all"]),
            ("Shows", app.buttons["library.Shows.all"]),
            ("Search", app.descendants(matching: .any)["search.results"]),
            ("Settings", app.buttons["look.customize"]),
        ]
        for (section, content) in sections {
            open(section, showing: content)
            XCTAssert(focusIsInPage, "\(section): focus should be in the page with the menu closed")
            // Down into the page, then Back until the menu has focus.
            remote.press(.down)
            settle(1)
            showMenu()
            XCTAssertEqual(menuFocus, section, "Back should land on \(section)'s own item in the menu")
            remote.press(.right)
            XCTAssert(waitUntil(self.focusIsInPage, timeout: 5), "Right should close the menu into \(section)")
        }

        // Back from a row below the fold: the page scrolls up, then the menu opens; the app stays.
        open("Home", showing: app.buttons["home.hero"])
        enter(homeRow("Recently Added", in: app))
        showMenu()
        XCTAssertEqual(menuFocus, "Home", "Back from deep in Home should reach the menu")
        remote.press(.right)
        XCTAssert(waitUntil(self.focusIsInPage, timeout: 5), "Right should close the menu into Home")

        // Back from deep in a stack: a movie's details page, then its grid, then the menu.
        open("Movies", showing: app.buttons["library.Movies.all"])
        let grid = openAll()
        select(grid.cells["Test Pattern"], in: app)
        openedDetails("Test Pattern")
        showMenu(presses: 6)
        XCTAssertEqual(menuFocus, "Movies")
        snapshot("netflix-menu-movies")

        // Switching back to a tab-bar look takes the side menu away.
        apply("Zen")
        XCTAssert(app.tabBars.buttons["Settings"].appears(within: 5), "Zen should bring the tab bar back")
        XCTAssertFalse(sidebar.exists, "the side menu should be gone")
    }

    // MARK: Steps

    private var sidebar: XCUIElement { app.collectionViews["Sidebar"] }

    private var focusedMenuCell: XCUIElement {
        sidebar.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
    }

    private var menuHasFocus: Bool { sidebar.exists && focusedMenuCell.exists }

    /// The name of the menu item with focus.
    private var menuFocus: String? {
        menuHasFocus ? focusedMenuCell.buttons.firstMatch.label : nil
    }

    /// Something in the page has focus, not the menu or the tab bar.
    private var focusIsInPage: Bool {
        guard let focused = focused(in: app), !menuHasFocus else { return false }
        let bar = app.tabBars.firstMatch
        return !bar.exists || !bar.frame.contains(focused.frame)
    }

    /// The menu's cell for `name`: the cell takes focus, not the button inside it.
    private func menuItem(_ name: String) -> XCUIElement {
        sidebar.cells.containing(NSPredicate(format: "label == %@", name)).firstMatch
    }

    /// Back until the side menu has focus, and never once more: Back on the menu leaves the app.
    private func showMenu(presses: Int = 4, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<presses where !menuHasFocus {
            remote.press(.menu)
            _ = waitUntil(self.menuHasFocus, timeout: 2)
        }
        XCTAssert(menuHasFocus, "Back did not open the side menu", file: file, line: line)
    }

    /// Opens a section through whichever navigation the look has and waits for `content`.
    private func open(_ section: String, showing content: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard sidebar.exists else { return openTab(section, showing: content, in: app, file: file, line: line) }
        showMenu(file: file, line: line)
        focus(menuItem(section), in: app, file: file, line: line)
        remote.press(.select)
        XCTAssert(content.appears(within: 10), "\(section) did not open from the side menu", file: file, line: line)
        if menuHasFocus { remote.press(.right) }
        XCTAssert(waitUntil(self.focusIsInPage, timeout: 5), "focus did not move into \(section)", file: file, line: line)
    }

    /// Settings → Look: the preset's chip. A change of navigation draws the sections again.
    private func apply(_ preset: String, file: StaticString = #filePath, line: UInt = #line) {
        open("Settings", showing: app.buttons["look.customize"], file: file, line: line)
        select(app.buttons["look.preset.\(preset)"], in: app, file: file, line: line)
        settle(2)
    }

    /// The details page for `title` is open with Play focused.
    private func openedDetails(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let name = app.descendants(matching: .any)["details.title"]
        let play = app.buttons["details.play"]
        XCTAssert(name.appears(within: 15) && play.appears(within: 5), "details page did not open", file: file, line: line)
        XCTAssertEqual(name.label, title, file: file, line: line)
        XCTAssert(waitUntil(play.hasFocus, timeout: 5), "Play should have focus when the page opens", file: file, line: line)
    }

    /// From the Movies page, which either navigation reaches: All Movies opens the grid.
    /// (`openGrid` goes through the tab bar, which the side menu replaces.)
    private func openAll(file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let grid = app.collectionViews["grid.Movies"]
        select(app.buttons["library.Movies.all"], in: app, file: file, line: line)
        XCTAssert(grid.appears(within: 10), "All did not open the Movies grid", file: file, line: line)
        // The grid exists as soon as the push starts; presses during it go nowhere.
        settle(1)
        return grid
    }

    /// A library page's row, once built: moves down the page until it is.
    private func pageRow(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = app.otherElements[id]
        for _ in 0..<8 {
            if row.appears(within: 4) { break }
            remote.press(.down)
        }
        XCTAssert(row.exists, "the page never showed \(id)", file: file, line: line)
        return row
    }

    /// Left along a row to its first card, then Right to the second. One Left more would open
    /// the side menu.
    private func toSecondCard() {
        for _ in 0..<8 where (focused(in: app)?.frame.minX ?? 0) > 300 {
            remote.press(.left)
            settle(0.4)
        }
        remote.press(.right)
    }

    /// Moves focus down the page until it is on one of `row`'s cards.
    private func enter(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        func inRow() -> Bool {
            guard let focused = focused(in: app)?.frame else { return false }
            return row.frame.contains(CGPoint(x: focused.midX, y: focused.midY))
        }
        for _ in 0..<8 where !inRow() {
            remote.press(.down)
            _ = waitUntil(inRow(), timeout: 1)
        }
        XCTAssert(inRow(), "focus never reached \(row)", file: file, line: line)
    }

    /// Seerr through Quick Connect, approved by the app's own Jellyfin session.
    private func signInToSeerr() {
        open("Settings", showing: app.textFields["seerr.address"])
        select(app.buttons["seerr.signIn"], in: app)
        XCTAssert(app.staticTexts["seerr.status"].appears(within: 30), "Seerr Quick Connect never signed in")
    }

    private func settle(_ seconds: TimeInterval = 1.5) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
