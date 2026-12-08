import XCTest

/// Presets against the local test server: each built-in applied and photographed,
/// and a custom preset that survives a relaunch. Each test starts signed out with
/// the look reset (`-reset`).
@MainActor
final class LookUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        app.launchArguments = ["-reset"]
    }

    /// Applies Zen, Cinema and Compact in turn and photographs Home, both grids and a details page.
    func testBuiltInPresets() throws {
        app.launch()
        signInWithPassword(to: server, in: app)
        XCTAssert(app.otherElements["home.Recently Added"].waitForExistence(timeout: 30), "Home never showed Recently Added")
        XCTAssert(app.otherElements["home.Next Up"].waitForExistence(timeout: 15), "Home never showed Next Up")

        for preset in ["Zen", "Cinema", "Compact"] {
            let name = preset.lowercased()
            openTab("Settings", showing: app.buttons["look.customize"], in: app)
            select(app.buttons["look.preset.\(preset)"], in: app)

            openTab("Home", showing: app.otherElements["home.Recently Added"], in: app)
            // Focus a card, so the Cinema background has a backdrop to follow.
            focus(app.otherElements["home.Recently Added"].buttons.firstMatch, in: app)
            settle()
            snapshot("\(name)-home")

            let shows = app.collectionViews["grid.Shows"]
            openTab("Shows", showing: shows, in: app)
            focus(shows.cells["Test Show"], in: app)
            settle()
            snapshot("\(name)-shows")

            let movies = app.collectionViews["grid.Movies"]
            openTab("Movies", showing: movies, in: app)
            focus(movies.cells["Test Pattern"], in: app)
            settle()
            snapshot("\(name)-movies")
            remote.press(.select)
            XCTAssert(waitUntil(app.staticTexts["details.title"].label == "Test Pattern"), "details page did not open")
            XCTAssert(waitUntil(app.buttons["details.play"].hasFocus), "Play should have focus when the page opens")
            settle()
            snapshot("\(name)-details")
            remote.press(.menu)
            XCTAssert(waitUntil(movies.cells["Test Pattern"].hasFocus), "Menu did not return to the grid")
        }
    }

    /// Hides Next Up, moves Movies to the top, saves the look as "Mine", then relaunches.
    func testCustomPresetPersists() throws {
        app.launch()
        signInWithPassword(to: server, in: app)
        XCTAssert(app.otherElements["home.Next Up"].waitForExistence(timeout: 30), "Home never showed Next Up")

        openTab("Settings", showing: app.buttons["look.customize"], in: app)
        select(app.buttons["look.customize"], in: app)
        let nextUp = app.buttons["look.row.Next Up"]
        select(nextUp, in: app)
        XCTAssert(waitUntil(nextUp.value as? String == "Hidden"), "Next Up did not hide")
        // Rows start Continue Watching, Next Up, Recently Added, Movies, Shows: three places up.
        focus(app.buttons["look.row.Movies.up"], in: app)
        for _ in 0..<3 { remote.press(.select) }
        XCTAssert(waitUntil(app.buttons["look.row.Movies"].frame.minY < app.buttons["look.row.Continue Watching"].frame.minY), "Movies did not move to the top")
        XCTAssert(app.staticTexts["look.current"].label.contains("Edited"))
        settle()
        snapshot("custom-editor")

        select(app.buttons["look.saveAsNew"], in: app)
        let field = app.textFields["look.name"]
        type("Mine", into: field, in: app)
        select(app.buttons["look.name.save"], in: app)
        XCTAssert(waitUntil(app.staticTexts["look.current"].label == "Mine"), "saving did not make Mine active, got \(app.staticTexts["look.current"].label)")
        remote.press(.menu)

        openTab("Home", showing: app.otherElements["home.Movies"], in: app)
        expectCustomHome()
        settle()
        snapshot("custom-home")

        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssert(app.otherElements["home.Movies"].waitForExistence(timeout: 30), "Home did not come back after the relaunch")
        expectCustomHome()
        openTab("Settings", showing: app.buttons["look.customize"], in: app)
        XCTAssert(app.buttons["look.preset.Mine"].exists, "the saved preset is gone after the relaunch")
    }

    /// Movies first, Next Up hidden.
    private func expectCustomHome(file: StaticString = #filePath, line: UInt = #line) {
        let movies = app.otherElements["home.Movies"]
        let recent = app.otherElements["home.Recently Added"]
        XCTAssert(recent.waitForExistence(timeout: 15), file: file, line: line)
        XCTAssert(movies.frame.minY < recent.frame.minY, "Movies should lead Home", file: file, line: line)
        XCTAssertFalse(app.otherElements["home.Next Up"].exists, "Next Up should be hidden", file: file, line: line)
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }
}
