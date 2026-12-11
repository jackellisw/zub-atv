import XCTest

/// The details page's extras against the local test server, in each built-in look's layout
/// (Zen: backdrop, Cinema: poster, Compact: minimal): HDR Demo's format badges, Test Pattern's
/// More Like This and Cast & Crew rows, a person's titles, and a show's rows. The cast and
/// genres come from the NFO files make-media.sh writes. Each test starts signed in with the
/// look reset (`-reset`).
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
        launchSignedIn(app, to: server)
        homeRow("Recently Added", in: app)

        for preset in ["Zen", "Cinema", "Compact"] {
            let name = preset.lowercased()
            openTab("Settings", showing: app.buttons["look.customize"], in: app)
            select(app.buttons["look.preset.\(preset)"], in: app)

            let movies = app.collectionViews["grid.Movies"]
            openGrid("Movies", in: app)
            select(movies.cells["HDR Demo"], in: app)
            XCTAssert(waitUntil(app.staticTexts["details.title"].label == "HDR Demo"), "HDR Demo did not open")
            for badge in ["4K", "HDR10", "5.1"] {
                XCTAssert(app.staticTexts["details.badge.\(badge)"].appears(within: 10), "HDR Demo has no \(badge) badge")
            }
            XCTAssertFalse(app.staticTexts["details.badge.Dolby Vision"].exists)
            settle()
            snapshot("\(name)-hdr-demo")
            remote.press(.menu)
            XCTAssert(waitUntil(movies.cells["HDR Demo"].hasFocus), "Menu did not return to the grid")

            select(movies.cells["Test Pattern"], in: app)
            XCTAssert(waitUntil(app.staticTexts["details.title"].label == "Test Pattern"), "Test Pattern did not open")
            XCTAssert(app.staticTexts["details.badge.HD"].appears(within: 10), "Test Pattern has no HD badge")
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
            let file = app.descendants(matching: .any)["details.file"]
            XCTAssert(file.exists, "no file footer")
            for fact in ["Test Pattern (2020).mkv", "H.264", "(1080p)", "AAC 2.0", "23.976 fps"] {
                XCTAssert(file.label.contains(fact), "the footer should say \(fact): \(file.label)")
            }
            settle()
            snapshot("\(name)-cast")

            if preset == "Zen" {
                remote.press(.select)
                XCTAssert(waitUntil(app.staticTexts["person.name"].label == "Ada Lumen"), "the person page did not open")
                let titles = app.otherElements["person.movie"]
                XCTAssert(titles.buttons["HDR Demo"].appears(within: 10), "Ada Lumen's movies should include HDR Demo")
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
        openGrid("Shows", in: app)
        select(shows.cells["Test Show"], in: app)
        XCTAssert(waitUntil(app.staticTexts["details.title"].label == "Test Show"), "Test Show did not open")
        XCTAssert(app.staticTexts["details.badge.HD"].appears(within: 10), "Test Show has no HD badge from its episode")
        focus(app.otherElements["details.cast"].buttons["Ada Lumen, Captain Ray"], in: app)
        XCTAssert(app.otherElements["details.similar"].buttons["Other Show"].exists, "More Like This should list Other Show")
        settle()
        snapshot("compact-show-extras")
    }

    /// Test Pattern's director and writer show under its overview; Settings > Details Page turns
    /// the director and the file footer off, and back on.
    func testFactsAndFooterFollowSettings() throws {
        launchSignedIn(app, to: server)
        homeRow("Recently Added", in: app)
        let movies = openGrid("Movies", in: app)
        select(movies.cells["Test Pattern"], in: app)
        let director = app.descendants(matching: .any)["details.fact.director"]
        let writers = app.descendants(matching: .any)["details.fact.writers"]
        let file = app.descendants(matching: .any)["details.file"]
        XCTAssert(director.appears(within: 10), "Test Pattern shows no director")
        XCTAssert(director.label.contains("Mira Okafor"), "the director should be Mira Okafor: \(director.label)")
        XCTAssert(writers.label.contains("Jon Vale"), "the writer should be Jon Vale: \(writers.label)")
        XCTAssert(file.exists, "no file footer")
        settle()
        snapshot("facts-on")

        let toggles = ["settings.details.fact.director", "settings.details.file"]
        func flip() {
            for id in toggles {
                select(app.buttons[id], in: app)
            }
        }
        remote.press(.menu)
        XCTAssert(waitUntil(movies.cells["Test Pattern"].hasFocus), "Menu did not return to the grid")
        openTab("Settings", showing: app.buttons["look.customize"], in: app)
        flip()
        XCTAssertEqual(app.buttons["settings.details.fact.director"].value as? String, "Off")
        settle()
        snapshot("settings-details")
        openGrid("Movies", in: app)
        select(movies.cells["Test Pattern"], in: app)
        XCTAssert(writers.appears(within: 10), "the writer should still show")
        XCTAssertFalse(director.exists, "the director should be turned off")
        XCTAssertFalse(file.exists, "the footer should be turned off")
        snapshot("facts-off")

        remote.press(.menu)
        XCTAssert(waitUntil(movies.cells["Test Pattern"].hasFocus), "Menu did not return to the grid")
        openTab("Settings", showing: app.buttons["look.customize"], in: app)
        flip()
        XCTAssertEqual(app.buttons["settings.details.fact.director"].value as? String, "On")
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }
}
