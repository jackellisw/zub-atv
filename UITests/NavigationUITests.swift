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

    /// From every level of Settings, Back goes up one: from a row on a category's page to the
    /// category, from the categories to the tab bar, never to the Apple TV's Home screen. The same
    /// from what Settings opens: the Look editor, a picker's options, the keyboard, Seerr's
    /// password form.
    func testBackFromSettingsStaysInApp() async throws {
        _ = try await SeerrTestServer.ready()
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")

        let rows = [
            ("account", "settings.signOut"), ("look", "look.customize"), ("topBar", "settings.topBar.Movies"),
            ("themeMusic", "settings.themeMusic"), ("requests", "seerr.signIn"), ("addons", "addons.link"), ("about", "settings.version"),
        ]
        for (page, row) in rows {
            openSettings("settings.page.\(page)", in: app)
            focus(app.descendants(matching: .any)[row], in: app)
            back(expecting: app.buttons["settings.page.\(page)"], from: row)
            backToNavigation(from: "the categories, after \(page)")
        }

        // The Look editor: Back closes it onto Customize.
        openSettings("settings.page.look", "look.customize", in: app)
        XCTAssert(app.staticTexts["look.current"].appears(within: 5), "the Look editor did not open")
        focus(app.buttons["look.option.palette"], in: app)
        back(expecting: app.buttons["look.customize"], from: "the Look editor")
        backToNavigation(from: "Customize after the editor")

        // A picker's options: Back closes them onto the picker.
        openSettings("settings.page.look", "look.preset", in: app)
        focus(app.buttons["look.preset.Compact"], in: app)
        back(expecting: app.buttons["look.preset"], from: "the presets")
        backToNavigation(from: "Preset after its options")

        // The keyboard of Seerr's address field.
        openSettings("settings.page.requests", in: app)
        select(app.textFields["seerr.address"], in: app)
        XCTAssert(app.keyboards.firstMatch.appears(within: 5), "no keyboard for the Seerr address")
        // Back while the keyboard is still sliding in goes nowhere.
        pause(1.5)
        remote.press(.menu)
        XCTAssert(waitUntil(!self.app.keyboards.firstMatch.exists && self.app.textFields["seerr.address"].hasFocus, timeout: 5) && inApp,
                  "Back should close the keyboard onto the Seerr address")
        backToNavigation(from: "the Seerr address after the keyboard")

        // Seerr's password form, then Quick Connect from it, which the app's own Jellyfin session approves.
        openSettings("settings.page.requests", "seerr.usePassword", in: app)
        XCTAssert(app.secureTextFields["seerr.password"].appears(within: 5), "no password form")
        focus(app.secureTextFields["seerr.password"], in: app)
        backToNavigation(from: "Seerr's password form")
        openSettings("settings.page.requests", "seerr.useQuickConnect", in: app)
        XCTAssert(app.descendants(matching: .any)["seerr.status"].appears(within: 30), "Seerr Quick Connect never signed in")
        // Discover joins the tab bar, which draws the page again.
        XCTAssert(app.tabBars.buttons["Discover"].appears(within: 5), "no Discover in the tab bar")
        pause(1)

        // Signed in to Seerr: the region's options, then Sign Out.
        select(app.buttons["seerr.region"], in: app)
        XCTAssert(app.buttons["seerr.region.GB"].appears(within: 5), "the region's options did not open")
        back(expecting: app.buttons["seerr.region"], from: "the region's options")
        // The sign-in drew the pages again, so the categories come back with focus on the first.
        focus(app.buttons["seerr.signOut"], in: app)
        remote.press(.menu)
        XCTAssert(waitUntil(self.app.buttons["settings.page.requests"].exists && self.inApp, timeout: 5),
                  "Back from Sign Out of Seerr should return to the categories")
        backToNavigation(from: "the categories, after Sign Out of Seerr")
    }

    /// Discover, the section Seerr adds: Back from deep in its rows, and from a title page it
    /// opens, comes back to the tab bar.
    func testBackFromDiscoverStaysInApp() async throws {
        _ = try await SeerrTestServer.ready()
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        signInToSeerr(in: app)

        let trending = app.otherElements["discover.Trending"]
        open("Discover", showing: trending)
        backToNavigation(from: "Discover's first row")

        open("Discover", showing: trending)
        XCTAssert(app.otherElements["discover.Popular Movies"].appears(within: 20), "Popular Movies never loaded")
        for _ in 0..<4 { remote.press(.down) }
        pause(1)
        backToNavigation(from: "deep in Discover")

        open("Discover", showing: trending)
        remote.press(.down)
        pause(1)
        let card = focused(in: app)
        remote.press(.select)
        XCTAssert(app.staticTexts["title.name"].appears(within: 15), "the title page did not open")
        pause(2)
        remote.press(.menu)
        XCTAssert(waitUntil(!self.app.staticTexts["title.name"].exists || !self.inApp, timeout: 5) && inApp,
                  "Back from a title page should return to Discover; focus is on \(card?.debugDescription ?? "?")")
        backToNavigation(from: "Discover after a title page")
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
        signInToSeerr(in: app)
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

    /// The same on a show's details page: Play, the seasons, the episodes, Cast & Crew, More Like
    /// This and About at the foot, then back up to Play.
    func testHoldingUpAndDownRunsThroughADetailsPage() throws {
        launchSignedIn(app, to: server)
        let grid = openGrid("Shows", in: app)
        select(grid.cells["Test Show"], in: app)
        let play = app.buttons["details.play"]
        XCTAssert(waitUntil(play.hasFocus), "Play should have focus when the page opens")
        XCTAssert(app.otherElements["details.cast"].appears(within: 15), "no Cast & Crew")
        let about = app.descendants(matching: .any)["details.about"]
        XCTAssert(about.appears(within: 15), "no About")

        for (way, move) in moves {
            move(.down)
            expectFocus(in: about, "\(way) Down from Play")
            move(.up)
            XCTAssert(waitUntil(play.hasFocus, timeout: 3),
                      "\(way) Up should run back to Play; focus is on \(focused(in: app)?.debugDescription ?? "nothing")")
        }
    }

    /// Select on a Next Up card opens the episode's show at that episode, with Play focused; it
    /// does not play. The episode is marked in its season's row, and focus going down into the
    /// row lands on it, with the lockup lifted above the row describing it. (Continue Watching
    /// draws the same card; Recently Added opens episodes alike.)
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
        // Nothing but the hero above the fold.
        let tabs = app.descendants(matching: .any)["details.seasons"]
        XCTAssertGreaterThanOrEqual(tabs.frame.minY, app.frame.maxY, "the season tabs peek above the fold")
        pause(1.5)
        snapshot("next-up-opens-show")
        // Down past the buttons and the season tabs, into the row.
        let belowTabs = { (self.focused(in: self.app)?.frame.minY ?? 0) > tabs.frame.maxY }
        for _ in 0..<4 where !belowTabs() {
            remote.press(.down)
            _ = waitUntil(belowTabs(), timeout: 1)
        }
        XCTAssert(waitUntil(episode.hasFocus, timeout: 5), "Down into the episodes should land on \(name); focus is on \(focused(in: app)?.debugDescription ?? "nothing")")
        // The lockup stays on screen above the tabs, describing the focused episode, and the
        // episodes have room under them.
        let heading = app.staticTexts["details.heading"]
        pause(1)
        let cast = app.otherElements["details.cast"]
        XCTAssertGreaterThanOrEqual(cast.frame.minY, app.frame.maxY, "Cast & Crew peeks under the episodes")
        XCTAssert(heading.label.contains(name), "the lockup should describe \(name): \(heading.label)")
        XCTAssertGreaterThan(heading.frame.minY, 0, "the lockup should stay on screen above the episodes")
        XCTAssertLessThan(heading.frame.maxY, tabs.frame.minY)
        XCTAssertLessThan(episode.frame.maxY, app.frame.maxY - 60, "the episodes should sit clear of the bottom edge")
        snapshot("next-up-episode-focused")
        // Down to Cast & Crew lifts the rows to the top of the screen; Up comes back to the episodes.
        remote.press(.down)
        XCTAssert(waitUntil(cast.frame.minY < 200 && heading.frame.maxY < 0, timeout: 3), "Cast & Crew should rise to the top: \(cast.frame)")
        remote.press(.up)
        XCTAssert(waitUntil(episode.hasFocus && cast.frame.minY >= self.app.frame.maxY && heading.frame.minY > 0, timeout: 3),
                  "Up should return to the episodes under the lockup: \(cast.frame), \(heading.frame)")
        // Back returns to Play first, then to the Next Up card.
        remote.press(.menu)
        XCTAssert(waitUntil(play.hasFocus, timeout: 5), "Back from the episodes should return to Play; focus is on \(focused(in: app)?.debugDescription ?? "nothing")")
        XCTAssert(waitUntil(tabs.frame.minY >= self.app.frame.maxY, timeout: 3), "Back should scroll the tabs away again")
        remote.press(.menu)
        XCTAssert(waitUntil(card.hasFocus, timeout: 5), "Back should return to the Next Up card")
    }

    /// Moving along the tab bar shows each section's page promptly, and only that page.
    func testTabBarShowsTheFocusedSection() throws {
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        let pages: [(String, XCUIElement)] = [
            ("Search", app.descendants(matching: .any)["search.results"]), ("Home", app.buttons["home.hero"]),
            ("Movies", app.buttons["library.Movies.all"]), ("Shows", app.buttons["library.Shows.all"]),
        ]
        focus(app.tabBars.buttons["Home"], in: app)
        for index in [2, 3, 2, 1, 0, 1, 2, 1] {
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

    /// The tab bar has focus.
    private var navigationHasFocus: Bool {
        app.tabBars.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists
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

    /// Back at most twice (a scrolled page goes to its top first) reaches the tab bar, with the
    /// app still on screen.
    private func backToNavigation(from place: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<2 where !navigationHasFocus && inApp {
            remote.press(.menu)
            _ = waitUntil(self.navigationHasFocus || !self.inApp, timeout: 3)
        }
        XCTAssert(inApp, "\(place): Back left the app", file: file, line: line)
        XCTAssert(navigationHasFocus, "\(place): Back did not reach the tab bar; focus is on \(focused(in: app)?.debugDescription ?? "nothing")", file: file, line: line)
        if !inApp { app.activate() }
        XCTAssertFalse(app.buttons["home.hero"].exists, "\(place): Back from a page should stop at the navigation before opening Home", file: file, line: line)
        // Back on another section's tab opens Home; only Back there leaves the app.
        remote.press(.menu)
        XCTAssert(waitUntil(self.app.buttons["home.hero"].exists || !self.inApp, timeout: 5) && inApp,
                  "\(place): Back from the tab bar should open Home, but \(inApp ? "Home did not open" : "it left the app")",
                  file: file, line: line)
        if !inApp {
            app.activate()
            XCTAssert(app.buttons["home.hero"].appears(within: 10), file: file, line: line)
        }
    }

    /// Opens a section from the tab bar and waits for `content`.
    private func open(_ section: String, showing content: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        openTab(section, showing: content, in: app, file: file, line: line)
    }

    private func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
