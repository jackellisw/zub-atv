import XCTest

/// The top bar every look shares, and the switch per library that takes a library out of it
/// (anime libraries start out). Each test starts signed in with the look reset (`-reset`).
@MainActor
final class TopBarUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        app.launchArguments = ["-reset"]
    }

    /// Search's icon, then Home, the libraries, and Settings' icon, Home in the pill.
    func testTopBarLaysOutTheSections() throws {
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        let names = app.tabBars.buttons.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(names, ["Search", "Home", "Movies", "Shows", "Settings"], "the top bar reads \(names)")
        XCTAssert(app.tabBars.buttons["Home"].isSelected, "Home should be the selected section")
        focus(app.tabBars.buttons["Movies"], in: app)
        XCTAssert(app.buttons["library.Movies.all"].appears(within: 5), "Movies did not open")
        focus(app.tabBars.buttons["Home"], in: app)
        XCTAssert(app.buttons["home.hero"].appears(within: 5), "Home did not open")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        snapshot("top-bar")
    }

    /// Hiding Shows in Settings takes it out of the top bar and leaves Home's Shows row; showing
    /// it again brings it back, and the choice outlives a relaunch.
    func testHidingALibraryTakesItOutOfTheTopBar() throws {
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")
        let shows = app.tabBars.buttons["Shows"]
        XCTAssert(shows.exists, "Shows should start in the top bar")

        setShown(false, "Shows")
        XCTAssert(waitUntil(!shows.exists, timeout: 5), "Shows is still in the top bar")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        snapshot("top-bar-shows-hidden")
        openTab("Home", showing: app.buttons["home.hero"], in: app)
        homeRow("Shows", in: app)

        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no Home after the relaunch")
        XCTAssertFalse(shows.exists, "Shows came back to the top bar after a relaunch")

        setShown(true, "Shows")
        XCTAssert(shows.appears(within: 5), "Shows did not come back to the top bar")
    }

    /// Settings → Top Bar: flips `library`'s switch to `shown`.
    private func setShown(_ shown: Bool, _ library: String, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.buttons["settings.topBar.\(library)"]
        openTab("Settings", showing: toggle, in: app, file: file, line: line)
        if (toggle.value as? String == "Shown") != shown { select(toggle, in: app, file: file, line: line) }
        XCTAssert(waitUntil(toggle.value as? String == (shown ? "Shown" : "Hidden"), timeout: 5),
                  "\(library) reads \(toggle.value ?? "nothing")", file: file, line: line)
    }
}
