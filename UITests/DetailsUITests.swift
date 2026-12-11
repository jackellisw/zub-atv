import XCTest

/// The details page against the local test server, in each built-in look's layout (Zen:
/// backdrop, Cinema: poster, Compact: minimal): only the hero shows until Down, HDR Demo's
/// standout format badges, Test Pattern's Cast & Crew and More Like This rows, a person's titles,
/// a show's rows, and About with the file at the foot. The cast and genres come from the NFO
/// files make-media.sh writes. Each test starts signed in with the look reset (`-reset`).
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
        let play = app.buttons["details.play"]
        let cast = app.otherElements["details.cast"]
        let similar = app.otherElements["details.similar"]

        for preset in ["Zen", "Cinema", "Compact"] {
            let name = preset.lowercased()
            applyPreset(preset, in: app)

            let movies = app.collectionViews["grid.Movies"]
            openGrid("Movies", in: app)
            select(movies.cells["HDR Demo"], in: app)
            XCTAssert(waitUntil(app.staticTexts["details.title"].label == "HDR Demo"), "HDR Demo did not open")
            for badge in ["4K", "HDR10"] {
                XCTAssert(app.staticTexts["details.badge.\(badge)"].appears(within: 10), "HDR Demo has no \(badge) badge")
            }
            XCTAssertFalse(app.staticTexts["details.badge.5.1"].exists, "a channel layout is for the footer, not the hero")
            XCTAssertFalse(app.staticTexts["details.badge.Dolby Vision"].exists)
            settle()
            snapshot("\(name)-hdr-demo")
            remote.press(.menu)
            XCTAssert(waitUntil(movies.cells["HDR Demo"].hasFocus), "Menu did not return to the grid")

            select(movies.cells["Test Pattern"], in: app)
            XCTAssert(waitUntil(app.staticTexts["details.title"].label == "Test Pattern"), "Test Pattern did not open")
            XCTAssert(waitUntil(play.hasFocus), "\(preset): Play should have focus when the page opens")
            XCTAssert(app.descendants(matching: .any)["details.file"].appears(within: 10), "Test Pattern's file never loaded")
            XCTAssert(cast.appears(within: 10), "no Cast & Crew")
            XCTAssertGreaterThanOrEqual(cast.frame.minY, app.frame.maxY, "\(preset): Cast & Crew peeks above the fold")
            settle()
            snapshot("\(name)-test-pattern")

            if preset == "Zen" {
                let trailer = app.buttons["details.trailer"]
                focus(trailer, in: app)
                settle()
                snapshot("round-button-caption")
            }

            let ada = cast.buttons["Ada Lumen, The Engineer"]
            focus(ada, in: app)
            XCTAssert(cast.buttons["Mira Okafor, Director"].exists, "Cast & Crew should list the director")
            settle()
            snapshot("\(name)-cast")
            focus(similar.buttons["HDR Demo"], in: app)
            XCTAssert(similar.buttons["Plain MP4"].exists, "More Like This should list Plain MP4 too")
            XCTAssertGreaterThan(similar.frame.minY, cast.frame.minY, "More Like This should follow Cast & Crew")
            let file = app.descendants(matching: .any)["details.file"]
            for fact in ["Test Pattern (2020).mkv", "H.264", "(1080p)", "AAC 2.0", "23.976 fps"] {
                XCTAssert(file.label.contains(fact), "the footer should say \(fact): \(file.label)")
            }
            settle()
            snapshot("\(name)-more-like-this")

            if preset == "Zen" {
                select(ada, in: app)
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
            // Back from below the buttons returns to Play, at the top, before it leaves the page.
            remote.press(.menu)
            XCTAssert(waitUntil(play.hasFocus, timeout: 5), "\(preset): Back from the rows should return to Play; focus is on \(focused(in: app)?.debugDescription ?? "nothing")")
            XCTAssert(waitUntil(cast.frame.minY >= self.app.frame.maxY, timeout: 3), "\(preset): Back should scroll the rows away")
            remote.press(.menu)
            XCTAssert(waitUntil(movies.cells["Test Pattern"].hasFocus), "Menu did not return to the grid")
        }

        // A show: cast from the series, the file from the episode Play starts, its look-alike.
        let shows = app.collectionViews["grid.Shows"]
        openGrid("Shows", in: app)
        select(shows.cells["Test Show"], in: app)
        XCTAssert(waitUntil(app.staticTexts["details.title"].label == "Test Show"), "Test Show did not open")
        let file = app.descendants(matching: .any)["details.file"]
        XCTAssert(file.appears(within: 10), "Test Show has no file footer from its episode")
        XCTAssert(file.label.contains("Test Show - S0"), "the footer should name an episode's file: \(file.label)")
        focus(cast.buttons["Ada Lumen, Captain Ray"], in: app)
        XCTAssert(similar.buttons["Other Show"].exists, "More Like This should list Other Show")
        settle()
        snapshot("compact-show-extras")
    }

    /// Test Pattern's director and writer show in About at the foot of the page, over the file;
    /// Settings > Details Page turns the director and the file off, and back on.
    func testFactsAndFooterFollowSettings() throws {
        launchSignedIn(app, to: server)
        homeRow("Recently Added", in: app)
        let movies = openGrid("Movies", in: app)
        select(movies.cells["Test Pattern"], in: app)
        let director = app.descendants(matching: .any)["details.fact.director"]
        let writers = app.descendants(matching: .any)["details.fact.writers"]
        let file = app.descendants(matching: .any)["details.file"]
        let about = app.descendants(matching: .any)["details.about"]
        XCTAssert(director.appears(within: 10), "Test Pattern shows no director")
        XCTAssert(director.label.contains("Mira Okafor"), "the director should be Mira Okafor: \(director.label)")
        XCTAssert(writers.label.contains("Jon Vale"), "the writer should be Jon Vale: \(writers.label)")
        XCTAssert(file.appears(within: 10), "no file footer")
        XCTAssertGreaterThanOrEqual(about.frame.minY, app.frame.maxY, "About should wait below the fold")

        // Down runs to About, the page's last stop, with the file in view under it.
        let inAbout = { self.focused(in: self.app).map { about.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) } ?? false }
        for _ in 0..<6 where !inAbout() {
            remote.press(.down)
            _ = waitUntil(inAbout(), timeout: 1)
        }
        XCTAssert(inAbout(), "Down should reach About; focus is on \(focused(in: app)?.debugDescription ?? "nothing")")
        settle()
        XCTAssertLessThanOrEqual(file.frame.maxY, app.frame.maxY, "the file should be on screen under About")
        snapshot("about-footer")

        let toggles = ["settings.details.fact.director", "settings.details.file"]
        func flip(to value: String) {
            openSettings("settings.page.detailsPage", in: app)
            for id in toggles {
                select(app.buttons[id], in: app)
                XCTAssert(waitUntil(self.app.buttons[id].value as? String == value, timeout: 3), "\(id) did not turn \(value)")
            }
        }
        remote.press(.menu)
        XCTAssert(waitUntil(app.buttons["details.play"].hasFocus, timeout: 5), "Back from About should return to Play")
        remote.press(.menu)
        XCTAssert(waitUntil(movies.cells["Test Pattern"].hasFocus), "Menu did not return to the grid")
        flip(to: "Off")
        settle()
        snapshot("settings-details")
        openGrid("Movies", in: app)
        select(movies.cells["Test Pattern"], in: app)
        XCTAssert(writers.appears(within: 10), "the writer should still show")
        XCTAssertFalse(director.exists, "the director should be turned off")
        XCTAssertFalse(file.exists, "the footer should be turned off")

        remote.press(.menu)
        XCTAssert(waitUntil(movies.cells["Test Pattern"].hasFocus), "Menu did not return to the grid")
        flip(to: "On")
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }
}
