import XCTest

/// The details page's extras against the local test server, in each built-in look's layout
/// (Zen: backdrop, Cinema: poster, Compact: minimal): HDR Demo's format badges, Test Pattern's
/// More Like This and Cast & Crew rows, a person's titles, and a show's rows. The cast and
/// genres come from the NFO files make-media.sh writes. Each test starts signed out (`-reset`).
@MainActor
final class DetailsUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        app.launchArguments = ["-reset"]
    }

    func testExtrasInEachLayout() throws {
        app.launch()
        signInWithPassword(to: server, in: app)
        XCTAssert(app.otherElements["home.Recently Added"].waitForExistence(timeout: 30), "Home never showed Recently Added")

        for preset in ["Zen", "Cinema", "Compact"] {
            let name = preset.lowercased()
            openTab("Settings", showing: app.buttons["look.customize"], in: app)
            select(app.buttons["look.preset.\(preset)"], in: app)

            let movies = app.collectionViews["grid.Movies"]
            openTab("Movies", showing: movies, in: app)
            select(movies.cells["HDR Demo"], in: app)
            XCTAssert(waitUntil(app.staticTexts["details.title"].label == "HDR Demo"), "HDR Demo did not open")
            for badge in ["4K", "HDR10", "5.1"] {
                XCTAssert(app.staticTexts["details.badge.\(badge)"].waitForExistence(timeout: 10), "HDR Demo has no \(badge) badge")
            }
            XCTAssertFalse(app.staticTexts["details.badge.Dolby Vision"].exists)
            settle()
            snapshot("\(name)-hdr-demo")
            remote.press(.menu)
            XCTAssert(waitUntil(movies.cells["HDR Demo"].hasFocus), "Menu did not return to the grid")

            select(movies.cells["Test Pattern"], in: app)
            XCTAssert(waitUntil(app.staticTexts["details.title"].label == "Test Pattern"), "Test Pattern did not open")
            XCTAssert(app.staticTexts["details.badge.HD"].waitForExistence(timeout: 10), "Test Pattern has no HD badge")
            settle()
            snapshot("\(name)-test-pattern")
            let similar = app.otherElements["details.similar"]
            focus(similar.buttons["HDR Demo"], in: app)
            XCTAssert(similar.buttons["Plain MP4"].exists, "More Like This should list Plain MP4 too")
            settle()
            snapshot("\(name)-more-like-this")
            let ada = app.otherElements["details.cast"].buttons["Ada Lumen, The Engineer"]
            focus(ada, in: app)
            XCTAssert(app.otherElements["details.cast"].buttons["Mira Okafor, Director"].exists, "Cast & Crew should list the director")
            settle()
            snapshot("\(name)-cast")

            if preset == "Zen" {
                remote.press(.select)
                XCTAssert(waitUntil(app.staticTexts["person.name"].label == "Ada Lumen"), "the person page did not open")
                let titles = app.otherElements["person.movie"]
                XCTAssert(titles.buttons["HDR Demo"].waitForExistence(timeout: 10), "Ada Lumen's movies should include HDR Demo")
                XCTAssert(app.otherElements["person.series"].buttons["Test Show"].exists, "Ada Lumen's shows should include Test Show")
                settle()
                snapshot("person")
                // A title on the person page opens its details.
                select(titles.buttons["HDR Demo"], in: app)
                XCTAssert(waitUntil(app.staticTexts["details.title"].label == "HDR Demo"), "HDR Demo did not open from the person page")
                remote.press(.menu)
                XCTAssert(waitUntil(app.staticTexts["person.name"].exists), "Menu did not return to the person page")
                remote.press(.menu)
                XCTAssert(waitUntil(ada.hasFocus), "Menu did not return to the cast row")
            }
            remote.press(.menu)
            XCTAssert(waitUntil(movies.cells["Test Pattern"].hasFocus), "Menu did not return to the grid")
        }

        // A show: cast from the series, badges from the episode Play starts, its look-alike.
        let shows = app.collectionViews["grid.Shows"]
        openTab("Shows", showing: shows, in: app)
        select(shows.cells["Test Show"], in: app)
        XCTAssert(waitUntil(app.staticTexts["details.title"].label == "Test Show"), "Test Show did not open")
        XCTAssert(app.staticTexts["details.badge.HD"].waitForExistence(timeout: 10), "Test Show has no HD badge from its episode")
        focus(app.otherElements["details.cast"].buttons["Ada Lumen, Captain Ray"], in: app)
        XCTAssert(app.otherElements["details.similar"].buttons["Other Show"].exists, "More Like This should list Other Show")
        settle()
        snapshot("compact-show-extras")
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }
}
