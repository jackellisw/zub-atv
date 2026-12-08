import XCTest

/// Grid scrolling against the 425-movie server. Run through scripts/perf-ui.sh, which
/// installs a fresh Release build first, reads what the app logs, then times launches.
/// Simulator numbers are indicative only; the real Apple TV is the judge.
@MainActor
final class PerfUITests: XCTestCase {
    func testSyncThenGridScroll() throws {
        guard let server = TestServer.bulk else {
            throw XCTSkip("run through scripts/perf-ui.sh, which passes scripts/test-server/bulk/.env")
        }
        let app = XCUIApplication()
        // Turns on the app's frame monitor, because XCTHitchMetric records nothing on the simulator.
        app.launchArguments = ["-frame-log"]
        app.launch()
        signInWithPassword(to: server, in: app)

        // First browse: wait for the full sync, then scroll to the bottom and back, which
        // fetches every poster from the server and leaves them on disk.
        let grid = app.collectionViews["grid.Movies"]
        XCTAssert(app.tabBars.buttons["Movies"].waitForExistence(timeout: 30))
        openTab("Movies", showing: grid, in: app)
        XCTAssert(waitUntil(app.staticTexts["grid.count"].label == "425", timeout: 120), "sync never reached 425 movies")
        focus(grid.cells.firstMatch, in: app)
        remote.press(.down, forDuration: 12)
        remote.press(.up, forDuration: 12)

        // A later session: a new process, posters on disk. Hold Down, then Up: the grid
        // scrolls as fast as focus repeats.
        app.terminate()
        app.launch()
        openTab("Movies", showing: grid, in: app)
        focus(grid.cells.firstMatch, in: app)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        for _ in 0..<5 {
            remote.press(.down, forDuration: 4)
            remote.press(.up, forDuration: 4)
        }
        // The monitor logs a run when scrolling settles; let it, before the app is torn down.
        RunLoop.current.run(until: Date().addingTimeInterval(3))
    }

    /// A first browse on a slow server, through scripts/perf-artwork.sh, which puts a proxy
    /// that holds each image request in front of the bulk server (665 movies, the owner's
    /// count) and reads what the app logs. Holds Down for 4 s through posters the server has
    /// never resized and waits for the visible ones; holds Down for 2 s more and opens the
    /// focused movie 2 s after the press ends. Both scrolls stay clear of the grid's end.
    func testFirstBrowseArtwork() throws {
        guard let server = TestServer.bulk else {
            throw XCTSkip("run through scripts/perf-artwork.sh, which passes scripts/test-server/bulk/.env")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-artwork-log"]
        app.launch()
        signInWithPassword(to: server, in: app)

        let grid = app.collectionViews["grid.Movies"]
        XCTAssert(app.tabBars.buttons["Movies"].waitForExistence(timeout: 30))
        openTab("Movies", showing: grid, in: app)
        let count = ProcessInfo.processInfo.environment["BULK_MOVIES"] ?? "425"
        XCTAssert(waitUntil(app.staticTexts["grid.count"].label == count, timeout: 120), "sync never reached \(count) movies")
        focus(grid.cells.firstMatch, in: app)
        RunLoop.current.run(until: Date().addingTimeInterval(4))

        remote.press(.down, forDuration: 4)
        RunLoop.current.run(until: Date().addingTimeInterval(30))

        remote.press(.down, forDuration: 2)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        remote.press(.select)
        XCTAssert(app.buttons["details.play"].waitForExistence(timeout: 10), "details page did not open")
        snapshot("first-browse-details-opened")
        RunLoop.current.run(until: Date().addingTimeInterval(15))
        snapshot("first-browse-details-loaded")
    }
}
