import XCTest

/// Moving around the app the way a person does: Back out of every part of Settings stays in
/// the app, holding Up or Down runs through a page's rows without sticking, and Continue
/// Watching and Next Up open the details page rather than playing. Each test starts signed in
/// with the look reset (`-reset`).
@MainActor
final class NavigationUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        app.launchArguments = ["-reset"]
    }

    /// From each control of Settings, and from each screen Settings opens (the Look editor, the
    /// keyboard, Seerr's password form, the region menu), Back comes back through Settings to the
    /// tab bar or the side menu, never to the Apple TV's Home screen. Under both navigations.
    func testBackFromSettingsStaysInApp() async throws {
        _ = try await SeerrTestServer.ready()
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")

        for look in ["Zen", "Netflix Style"] {
            apply(look)
            let controls = ["look.customize", "look.preset.Compact", "seerr.address", "seerr.signIn", "addons.link"]
            for id in controls {
                open("Settings", showing: app.buttons["look.customize"])
                focus(app.descendants(matching: .any)[id], in: app)
                backToNavigation(from: "\(look): \(id)")
            }

            // The Look editor, a full-screen cover: Back closes it onto Customize.
            open("Settings", showing: app.buttons["look.customize"])
            select(app.buttons["look.customize"], in: app)
            XCTAssert(app.staticTexts["look.current"].appears(within: 5), "the Look editor did not open")
            focus(app.buttons["look.option.palette"], in: app)
            back(expecting: app.buttons["look.customize"], from: "\(look): the Look editor")
            backToNavigation(from: "\(look): Customize after the editor")

            // The keyboard of Seerr's address field.
            open("Settings", showing: app.buttons["look.customize"])
            select(app.textFields["seerr.address"], in: app)
            XCTAssert(app.keyboards.firstMatch.appears(within: 5), "no keyboard for the Seerr address")
            // Back while the keyboard is still sliding in goes nowhere.
            pause(1.5)
            remote.press(.menu)
            XCTAssert(waitUntil(!self.app.keyboards.firstMatch.exists && self.app.textFields["seerr.address"].hasFocus, timeout: 5) && inApp,
                      "\(look): Back should close the keyboard onto the Seerr address")
            backToNavigation(from: "\(look): the Seerr address after the keyboard")
        }

        // Seerr's password form, then Quick Connect from it, which the app's own Jellyfin session approves.
        open("Settings", showing: app.buttons["look.customize"])
        select(app.buttons["Use Password"], in: app)
        XCTAssert(app.secureTextFields["seerr.password"].appears(within: 5), "no password form")
        focus(app.secureTextFields["seerr.password"], in: app)
        backToNavigation(from: "Netflix Style: Seerr's password form")
        open("Settings", showing: app.buttons["look.customize"])
        select(app.buttons["Use Quick Connect"], in: app)
        XCTAssert(app.staticTexts["seerr.status"].appears(within: 30), "Seerr Quick Connect never signed in")

        // Signed in to Seerr: Sign Out and the region menu.
        for look in ["Netflix Style", "Zen"] {
            apply(look)
            open("Settings", showing: app.buttons["look.customize"])
            focus(app.buttons["seerr.signOut"], in: app)
            backToNavigation(from: "\(look): Sign Out of Seerr")

            open("Settings", showing: app.buttons["look.customize"])
            // The menu's button takes focus as an element of its own, so the arrows go by place.
            let region = app.buttons["seerr.region"]
            focus(app.buttons["seerr.signOut"], in: app)
            remote.press(.right)
            XCTAssert(waitUntil(self.isOn(region), timeout: 5), "Right from Sign Out should reach the region menu")
            remote.press(.select)
            XCTAssert(waitUntil(!self.isOn(region), timeout: 5), "the region menu did not open")
            back(expecting: app.buttons["seerr.region"], from: "\(look): the region menu")
            backToNavigation(from: "\(look): the region button after its menu")
        }
    }

    /// Discover, the section Seerr adds: Back from deep in its rows, and from a title page it
    /// opens, comes back to the tab bar or the side menu.
    func testBackFromDiscoverStaysInApp() async throws {
        _ = try await SeerrTestServer.ready()
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        open("Settings", showing: app.buttons["look.customize"])
        select(app.buttons["seerr.signIn"], in: app)
        XCTAssert(app.staticTexts["seerr.status"].appears(within: 30), "Seerr Quick Connect never signed in")

        for look in ["Zen", "Netflix Style"] {
            apply(look)
            let trending = app.otherElements["discover.Trending"]
            open("Discover", showing: trending)
            backToNavigation(from: "\(look): Discover's first row")

            open("Discover", showing: trending)
            XCTAssert(app.otherElements["discover.Popular Movies"].appears(within: 20), "Popular Movies never loaded")
            for _ in 0..<4 { remote.press(.down) }
            pause(1)
            backToNavigation(from: "\(look): deep in Discover")

            open("Discover", showing: trending)
            remote.press(.down)
            pause(1)
            let card = focused(in: app)
            remote.press(.select)
            XCTAssert(app.staticTexts["title.name"].appears(within: 15), "\(look): the title page did not open")
            pause(2)
            remote.press(.menu)
            XCTAssert(waitUntil(!self.app.staticTexts["title.name"].exists || !self.inApp, timeout: 5) && inApp,
                      "\(look): Back from a title page should return to Discover; focus is on \(card?.debugDescription ?? "?")")
            backToNavigation(from: "\(look): Discover after a title page")
        }
    }

    /// Holding Down from the top of Home runs through every row to the last, and holding Up
    /// runs back to the tab bar, without sticking on the banner or any row on the way.
    func testHoldingUpAndDownRunsThroughHome() throws {
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        homeRow("Next Up", in: app)
        focus(app.tabBars.buttons["Home"], in: app)

        for (way, move) in moves {
            move(.down)
            expectFocus(in: app.otherElements["home.Shows"], "\(way) Down from the top of Home")
            move(.up)
            XCTAssert(waitUntil(self.app.tabBars.buttons["Home"].hasFocus, timeout: 3),
                      "\(way) Up should run back to the tab bar; focus is on \(focused(in: app)?.debugDescription ?? "nothing")")
        }
    }

    /// The same on a library page, with Seerr's rows (built as they near the screen) between
    /// the library's own rows and All Movies at the foot.
    func testHoldingUpAndDownRunsThroughALibraryPage() async throws {
        _ = try await SeerrTestServer.ready()
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        openTab("Settings", showing: app.buttons["look.customize"], in: app)
        select(app.buttons["seerr.signIn"], in: app)
        XCTAssert(app.staticTexts["seerr.status"].appears(within: 30), "Seerr Quick Connect never signed in")
        focus(app.tabBars.buttons["Movies"], in: app)
        XCTAssert(app.otherElements["library.Movies.Trending"].appears(within: 20), "Trending never loaded")
        pause(2)

        for (way, move) in moves {
            move(.down)
            XCTAssert(waitUntil(self.app.buttons["library.Movies.allRow"].hasFocus, timeout: 3),
                      "\(way) Down should reach All Movies at the foot of the page; focus is on \(focused(in: app)?.debugDescription ?? "nothing")")
            move(.up)
            XCTAssert(waitUntil(self.app.tabBars.buttons["Movies"].hasFocus, timeout: 3),
                      "\(way) Up should run back to the tab bar; focus is on \(focused(in: app)?.debugDescription ?? "nothing")")
        }
    }

    /// The same on a show's details page: Play, the seasons, the episodes, More Like This and
    /// Cast & Crew, then back up to Play.
    func testHoldingUpAndDownRunsThroughADetailsPage() throws {
        launchSignedIn(app, to: server)
        let grid = openGrid("Shows", in: app)
        select(grid.cells["Test Show"], in: app)
        let play = app.buttons["details.play"]
        XCTAssert(waitUntil(play.hasFocus), "Play should have focus when the page opens")
        XCTAssert(app.otherElements["details.cast"].appears(within: 15), "no Cast & Crew")

        for (way, move) in moves {
            move(.down)
            expectFocus(in: app.otherElements["details.cast"], "\(way) Down from Play")
            move(.up)
            XCTAssert(waitUntil(play.hasFocus, timeout: 3),
                      "\(way) Up should run back to Play; focus is on \(focused(in: app)?.debugDescription ?? "nothing")")
        }
    }

    /// Select on a Next Up card opens the episode's show at that episode, with Play focused; it
    /// does not play. The episode is marked in its season's row, and focus going down into the
    /// row lands on it. (Continue Watching draws the same card; Recently Added opens episodes alike.)
    func testNextUpOpensTheShowAtTheEpisode() throws {
        launchSignedIn(app, to: server)
        let card = homeRow("Next Up", in: app).buttons.firstMatch
        let name = card.label
        select(card, in: app)
        let play = app.buttons["details.play"]
        XCTAssert(play.appears(within: 10), "Select on \(name) in Next Up should open its show's details page")
        XCTAssertFalse(app.descendants(matching: .any)["player.transport"].exists, "the player should not start")
        XCTAssert(waitUntil(play.hasFocus, timeout: 5), "Play should have focus on the details page")
        XCTAssertNotEqual(app.descendants(matching: .any)["details.title"].label, name, "the page should be the show's, not the episode's")
        let episode = app.otherElements["details.episodes"].buttons[name]
        XCTAssert(episode.appears(within: 5), "\(name) should show in its season's row")
        XCTAssert(episode.isSelected, "\(name) should be the selected episode")
        snapshot("next-up-opens-show")
        // Down past the buttons and the season tabs, into the row.
        let tabs = app.descendants(matching: .any)["details.seasons"]
        let belowTabs = { (self.focused(in: self.app)?.frame.minY ?? 0) > tabs.frame.maxY }
        for _ in 0..<4 where !belowTabs() {
            remote.press(.down)
            _ = waitUntil(belowTabs(), timeout: 1)
        }
        XCTAssert(waitUntil(episode.hasFocus, timeout: 5), "Down into the episodes should land on \(name); focus is on \(focused(in: app)?.debugDescription ?? "nothing")")
        snapshot("next-up-episode-focused")
        remote.press(.menu)
        XCTAssert(waitUntil(card.hasFocus, timeout: 5), "Back should return to the Next Up card")
    }

    /// Moving along the tab bar shows each section's page promptly, and only that page.
    func testTabBarShowsTheFocusedSection() throws {
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        let pages: [(String, XCUIElement)] = [
            ("Home", app.buttons["home.hero"]), ("Movies", app.buttons["library.Movies.all"]),
            ("Shows", app.buttons["library.Shows.all"]), ("Search", app.descendants(matching: .any)["search.results"]),
        ]
        focus(app.tabBars.buttons["Home"], in: app)
        for index in [1, 2, 3, 2, 1, 0, 1, 0] {
            let (name, page) = pages[index]
            remote.press(app.tabBars.buttons[name].frame.midX > focused(in: app)!.frame.midX ? .right : .left)
            XCTAssert(waitUntil(self.app.tabBars.buttons[name].hasFocus, timeout: 2), "focus did not move to \(name); it is on \(focused(in: app)?.debugDescription ?? "nothing")")
            XCTAssert(page.appears(within: 1), "\(name)'s page did not show within a second")
            for (other, otherPage) in pages where other != name {
                XCTAssert(waitUntil(!otherPage.exists, timeout: 1), "\(other)'s page still shows on \(name)")
            }
            snapshot("tab-\(name.lowercased())-\(index)")
        }
    }

    // MARK: Steps

    /// Holding an arrow, and pressing it again and again.
    private var moves: [(String, (XCUIRemote.Button) -> Void)] {
        [("holding", { self.hold($0) }), ("pressing", { self.tap($0) })]
    }

    /// Holds an arrow down, as the remote does: tvOS repeats the move while it is held.
    private func hold(_ button: XCUIRemote.Button, seconds: TimeInterval = 6) {
        remote.press(button, forDuration: seconds)
    }

    /// Presses an arrow as fast as a person can, about four times a second.
    private func tap(_ button: XCUIRemote.Button, times: Int = 25) {
        for _ in 0..<times { remote.press(button) }
    }

    private func expectFocus(in row: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        func inRow() -> Bool {
            guard row.exists, let focused = focused(in: app)?.frame else { return false }
            return row.frame.contains(CGPoint(x: focused.midX, y: focused.midY))
        }
        XCTAssert(waitUntil(inRow(), timeout: 3),
                  "\(what) should reach \(row.identifier); focus is on \(focused(in: app)?.debugDescription ?? "nothing")", file: file, line: line)
    }

    private var sidebar: XCUIElement { app.collectionViews["Sidebar"] }

    private var menuHasFocus: Bool {
        sidebar.exists && sidebar.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists
    }

    /// The tab bar or the side menu has focus.
    private var navigationHasFocus: Bool {
        if sidebar.exists { return menuHasFocus }
        return app.tabBars.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists
    }

    /// Focus is on `element`, or on the element a menu's button puts in its place.
    private func isOn(_ element: XCUIElement) -> Bool {
        guard !element.hasFocus else { return true }
        guard let focused = focused(in: app)?.frame else { return false }
        return element.frame.insetBy(dx: -20, dy: -20).contains(CGPoint(x: focused.midX, y: focused.midY))
    }

    /// The app is still the one on screen.
    private var inApp: Bool { app.state == .runningForeground }

    /// Back once, and `expecting` has focus, in the app.
    private func back(expecting element: XCUIElement, from place: String, file: StaticString = #filePath, line: UInt = #line) {
        remote.press(.menu)
        XCTAssert(waitUntil(self.isOn(element) || !self.inApp, timeout: 5) && inApp,
                  "\(place): Back should return to \(element), but \(inApp ? "focus is on \(focused(in: app)?.debugDescription ?? "nothing")" : "the app left the screen")",
                  file: file, line: line)
    }

    /// Back at most twice (a scrolled page goes to its top first) reaches the tab bar or the side
    /// menu, with the app still on screen.
    private func backToNavigation(from place: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<2 where !navigationHasFocus && inApp {
            remote.press(.menu)
            _ = waitUntil(self.navigationHasFocus || !self.inApp, timeout: 3)
        }
        XCTAssert(inApp, "\(place): Back left the app", file: file, line: line)
        XCTAssert(navigationHasFocus, "\(place): Back did not reach the \(sidebar.exists ? "side menu" : "tab bar"); focus is on \(focused(in: app)?.debugDescription ?? "nothing")", file: file, line: line)
        if !inApp { app.activate() }
        XCTAssertFalse(app.buttons["home.hero"].exists, "\(place): Back from a page should stop at the navigation before opening Home", file: file, line: line)
        // Back on another section's tab or menu item opens Home; only Back there leaves the app.
        remote.press(.menu)
        XCTAssert(waitUntil(self.app.buttons["home.hero"].exists || !self.inApp, timeout: 5) && inApp,
                  "\(place): Back from the \(sidebar.exists ? "side menu" : "tab bar") should open Home, but \(inApp ? "Home did not open" : "it left the app")",
                  file: file, line: line)
        if !inApp {
            app.activate()
            XCTAssert(app.buttons["home.hero"].appears(within: 10), file: file, line: line)
        }
    }

    /// Opens a section through whichever navigation the look has and waits for `content`.
    private func open(_ section: String, showing content: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        guard sidebar.exists else { return openTab(section, showing: content, in: app, file: file, line: line) }
        for _ in 0..<4 where !menuHasFocus {
            remote.press(.menu)
            _ = waitUntil(self.menuHasFocus || !self.inApp, timeout: 2)
        }
        XCTAssert(menuHasFocus && inApp, "Back did not open the side menu", file: file, line: line)
        focus(sidebar.cells.containing(NSPredicate(format: "label == %@", section)).firstMatch, in: app, file: file, line: line)
        remote.press(.select)
        XCTAssert(content.appears(within: 10), "\(section) did not open from the side menu", file: file, line: line)
        if menuHasFocus { remote.press(.right) }
        XCTAssert(waitUntil(!self.menuHasFocus, timeout: 5), "focus did not move into \(section)", file: file, line: line)
    }

    /// Settings → Look: the preset's chip. A change of navigation draws the sections again.
    private func apply(_ preset: String, file: StaticString = #filePath, line: UInt = #line) {
        open("Settings", showing: app.buttons["look.customize"], file: file, line: line)
        select(app.buttons["look.preset.\(preset)"], in: app, file: file, line: line)
        pause(2)
    }

    private func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
