import XCTest

/// The service-style presets against the local Jellyfin (up.sh) and Seerr (seerr-up.sh): each
/// applied from Settings → Look and photographed on Home, a library page, the full grid and a
/// details page; and the top bar reaching every section under a service style.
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

    /// Each style in turn: Home, the Movies page on its Trending row, the full Movies grid and a movie's details page. Seerr fills
    /// the Trending rows that Netflix Style numbers; without it the test skips.
    func testServiceStyles() async throws {
        _ = try await SeerrTestServer.ready()
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        signInToSeerr(in: app)

        for (preset, name) in Self.styles {
            applyPreset(preset, in: app)

            open("Home", showing: app.buttons["home.hero"])
            settle(3)
            snapshot("\(name)-home")
            // Home's rows, with the look's cards and focus effect.
            enter(homeRow("Recently Added", in: app))
            settle(2)
            snapshot("\(name)-home-rows")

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
            // Back to the Movies page, which the next style opens on: the tab keeps its stack.
            remote.press(.menu)
            XCTAssert(app.buttons["library.Movies.all"].appears(within: 5), "Menu did not return to the Movies page")
        }
    }

    /// Netflix Style keeps the top bar every look shares: Search, Home, Discover once Seerr is
    /// signed in, the libraries and Settings, each opening its page, with the user's and the app's
    /// marks at either end. Signed out of Seerr, the billboard shows the library's newest titles,
    /// so it offers Play.
    func testTopBarReachesEverySection() async throws {
        _ = try await SeerrTestServer.ready()
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        applyPreset("Netflix Style", in: app)

        open("Home", showing: app.buttons["home.hero"])
        let play = app.buttons["home.hero.play"]
        XCTAssert(play.appears(within: 5), "the billboard should offer Play for a title the server has")
        focus(play, in: app)
        settle(2)
        snapshot("netflix-billboard-play")

        signInToSeerr(in: app)
        XCTAssert(app.tabBars.buttons["Discover"].appears(within: 10), "no Discover in the top bar after the Seerr sign-in")
        let names = app.tabBars.buttons.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(names, ["Search", "Home", "Discover", "Movies", "Shows", "Settings"], "the top bar reads \(names)")
        let sections: [(String, XCUIElement)] = [
            ("Search", app.descendants(matching: .any)["search.results"]),
            ("Home", app.buttons["home.hero"]),
            ("Discover", app.otherElements["discover.Trending"]),
            ("Movies", app.buttons["library.Movies.all"]),
            ("Shows", app.buttons["library.Shows.all"]),
            ("Settings", app.buttons["settings.page.look"]),
        ]
        for (section, content) in sections {
            focus(app.tabBars.buttons[section], in: app)
            XCTAssert(content.appears(within: 5), "\(section) did not open from the top bar")
        }
        focus(app.tabBars.buttons["Home"], in: app)
        settle(2)
        snapshot("netflix-top-bar")
    }

    // MARK: Steps

    /// Opens a section from the tab bar and waits for `content`.
    private func open(_ section: String, showing content: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        openTab(section, showing: content, in: app, file: file, line: line)
    }

    /// The details page for `title` is open with Play focused.
    private func openedDetails(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let name = app.descendants(matching: .any)["details.title"]
        let play = app.buttons["details.play"]
        XCTAssert(name.appears(within: 15) && play.appears(within: 5), "details page did not open", file: file, line: line)
        XCTAssertEqual(name.label, title, file: file, line: line)
        XCTAssert(waitUntil(play.hasFocus, timeout: 5), "Play should have focus when the page opens", file: file, line: line)
    }

    /// From the Movies page: All Movies opens the grid.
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

    /// Left along a row to its first card, then Right to the second.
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

    private func settle(_ seconds: TimeInterval = 1.5) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
