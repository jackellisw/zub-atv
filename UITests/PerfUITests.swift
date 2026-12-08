import XCTest

/// Launch time and grid scrolling against the 425-movie server. Run through
/// scripts/perf-ui.sh, which installs a fresh Release build first and reads the
/// launch timings the app logs. Simulator numbers are indicative only; the real
/// Apple TV is the judge.
@MainActor
final class PerfUITests: XCTestCase {
    private static let launches = 10

    func testLaunchAndGridScroll() throws {
        let server = try XCTUnwrap(TestServer.bulk, "run through scripts/perf-ui.sh, which passes scripts/test-server/bulk/.env")
        let app = XCUIApplication()
        app.launch()
        signInWithPassword(to: server, in: app)

        // Wait for the full sync, then page through the grid once so the posters
        // are on disk, as they are for someone who has browsed before.
        let grid = app.otherElements["grid.Movies"]
        XCTAssert(app.tabBars.buttons["Movies"].waitForExistence(timeout: 30))
        openTab("Movies", showing: grid, in: app)
        XCTAssert(waitUntil(app.staticTexts["grid.count"].label == "425", timeout: 120), "sync never reached 425 movies")
        focus(grid.buttons.firstMatch, in: app)
        remote.press(.down, forDuration: 12)

        // Warm-cache cold launches: each one logs "main" and "home-ready" with their time
        // since process start. -frame-log turns on the grid's frame monitor for the next part.
        app.launchArguments = ["-frame-log"]
        for _ in 0..<Self.launches {
            app.terminate()
            app.launch()
            XCTAssert(app.otherElements["home.Recently Added"].waitForExistence(timeout: 10), "Home did not show cached rows")
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }

        // Hold Down, then Up, on the remote: the grid scrolls as fast as focus repeats.
        // XCTHitchMetric records nothing on the simulator, so the app logs late frames itself.
        openTab("Movies", showing: grid, in: app)
        focus(grid.buttons.firstMatch, in: app)
        for _ in 0..<5 {
            remote.press(.down, forDuration: 4)
            remote.press(.up, forDuration: 4)
        }
        // The monitor logs a run when scrolling settles; let it, before the app is torn down.
        RunLoop.current.run(until: Date().addingTimeInterval(3))
    }
}
