import XCTest

/// Sign-in and browsing against the local test server, driven with the Siri Remote.
/// Each test starts signed out (`-reset`).
@MainActor
final class BrowseUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.current, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        app.launchArguments = ["-reset"]
    }

    func testPasswordSignInThenBrowse() throws {
        app.launch()
        enterAddress()
        snapshot("setup")
        connect()

        select(app.buttons["setup.usePassword"], in: app)
        type(server.user, into: app.textFields["signIn.username"], in: app)
        type(server.password, into: app.secureTextFields["signIn.password"], in: app)
        select(app.buttons["signIn.submit"], in: app)

        // Home: rows from the cache and Next Up from the server.
        XCTAssert(app.otherElements["home.Recently Added"].waitForExistence(timeout: 30), "Home never showed Recently Added")
        XCTAssert(app.otherElements["home.Next Up"].waitForExistence(timeout: 15), "Home never showed Next Up")
        settle()
        snapshot("home")

        // Movies grid, then a movie's details page and Play.
        openTab("Movies", showing: app.otherElements["grid.Movies"], in: app)
        XCTAssert(app.otherElements["grid.Movies"].waitForExistence(timeout: 10))
        let movie = app.otherElements["grid.Movies"].buttons["Test Pattern"]
        focus(movie, in: app)
        settle()
        snapshot("movies-grid")
        remote.press(.select)
        XCTAssert(waitUntil(app.staticTexts["details.title"].label == "Test Pattern"), "details page did not open")
        let play = app.buttons["details.play"]
        XCTAssert(waitUntil(play.hasFocus), "Play should have focus when the page opens")
        settle()
        snapshot("movie-details")
        remote.press(.select)
        expectPlaceholder(title: "Test Pattern")
        snapshot("playback-placeholder")
        remote.press(.menu)
        XCTAssert(play.waitForExistence(timeout: 5))
        remote.press(.menu)

        // A show's details page: Play picks the next episode to watch.
        openTab("Shows", showing: app.otherElements["grid.Shows"], in: app)
        select(app.otherElements["grid.Shows"].buttons["Test Show"], in: app)
        XCTAssert(waitUntil(app.staticTexts["details.title"].label == "Test Show"), "show page did not open")
        XCTAssert(waitUntil(play.label.contains("S1 E2") || play.label.contains("S2")), "Play should name the next episode, got \(play.label)")
        settle()
        snapshot("show-details")
        focus(app.otherElements["details.episodes"].buttons["Pilot"], in: app)
        settle()
        snapshot("show-episodes")
        // The server is seeded with S1 E1 watched, so Play starts S1 E2.
        let next = play.label.contains("S1 E2") ? "Second Light" : nil
        select(play, in: app)
        expectPlaceholder(title: next)
    }

    func testQuickConnectSignIn() async throws {
        app.launch()
        enterAddress()
        connect()
        let code = app.staticTexts["quickConnect.code"]
        XCTAssert(code.waitForExistence(timeout: 10))
        XCTAssertEqual(code.label.count, 6, "expected a six-digit code, got \(code.label)")
        snapshot("quick-connect")

        try await server.authorizeQuickConnect(code.label)
        XCTAssert(app.tabBars.buttons["Home"].waitForExistence(timeout: 20), "Quick Connect never finished signing in")
        XCTAssert(app.otherElements["home.Recently Added"].waitForExistence(timeout: 30))
    }

    // MARK: Steps

    private func enterAddress() {
        let address = app.textFields["setup.address"]
        XCTAssert(address.waitForExistence(timeout: 10), "setup did not show")
        type(server.url, into: address, in: app)
    }

    private func connect() {
        select(app.buttons["setup.connect"], in: app)
        XCTAssert(app.staticTexts["quickConnect.code"].waitForExistence(timeout: 15), "Quick Connect did not start")
    }

    /// The placeholder the player will replace: the resolved stream's title and URL.
    private func expectPlaceholder(title: String?) {
        let url = app.staticTexts["playback.url"]
        XCTAssert(url.waitForExistence(timeout: 15), "Play did not resolve a stream")
        XCTAssert(url.label.hasPrefix(server.url), "stream URL should point at the server: \(url.label)")
        if let title {
            let shown = app.staticTexts["playback.title"].label
            XCTAssert(shown.contains(title), "expected the stream for \(title), got \(shown)")
        }
    }

    /// Lets artwork fade in and focus animations end before a screenshot.
    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }
}
