import XCTest

/// The details page's season picker, watched-state actions and Trailer button against the local
/// test server. Long Saga (make-media.sh) has Specials and 16 seasons of one episode each, some
/// with long names; Test Pattern has a trailer file beside it; HDR Demo's only trailer is on
/// YouTube, which no simulator has an app for. Each test starts signed in with the look reset.
@MainActor
final class DetailsActionsUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!
    private var seasons: XCUIElement { app.otherElements["details.seasons"] }
    private var episodes: XCUIElement { app.otherElements["details.episodes"] }

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        app.launchArguments = ["-reset"]
    }

    /// Every season name stays on one line in every built-in look, however long, and the tabs
    /// scroll sideways to the last season.
    func testLongSeasonNamesStayOnOneLine() throws {
        launchSignedIn(app, to: server)
        homeRow("Recently Added", in: app)

        for preset in ["Zen", "Cinema", "Compact", "Netflix Style", "Apple TV Style", "Max Style", "Paramount+ Style"] {
            openTab("Settings", showing: app.buttons["look.customize"], in: app)
            select(app.buttons["look.preset.\(preset)"], in: app)
            openLongSaga()

            let tabs = seasons.buttons.allElementsBoundByIndex
            XCTAssertEqual(tabs.count, 17, "\(preset): expected Specials and 16 seasons")
            let oneLine = try XCTUnwrap(tabs.first { $0.label == "Season 1" }).frame.height
            for tab in tabs {
                XCTAssertEqual(tab.frame.height, oneLine, accuracy: 1, "\(preset): \(tab.label) is not one line high")
                XCTAssertLessThan(tab.frame.width, 620, "\(preset): \(tab.label) is wider than a tab may be")
            }
            focus(seasons.buttons["Season 2: The Long Name of the Arc"], in: app)
            snapshot("seasons-\(preset.lowercased().filter(\.isLetter))")

            // The row scrolls to the last season, and focusing a tab shows its episodes.
            focus(seasons.buttons["Season 16"], in: app)
            XCTAssert(waitUntil(self.episodes.buttons["Chapter 16"].exists), "\(preset): Season 16's episode did not show")
            let last = seasons.buttons["Season 16"].frame
            XCTAssertLessThanOrEqual(last.maxX, app.frame.maxX, "\(preset): the last season is off screen")
            if preset == "Zen" { snapshot("seasons-scrolled") }
            remote.press(.menu)
            XCTAssert(waitUntil(!self.seasons.exists), "\(preset): Menu did not leave the show")
        }
    }

    /// A long press on a season marks its episodes watched, on the page at once and on the server;
    /// a second one marks them unwatched again.
    func testMarkSeasonWatched() async throws {
        let server = server!
        addTeardownBlock { try await server.setPlayed(false, "Season", named: "Season 3", in: "Long Saga") }
        launchSignedIn(app, to: server)
        homeRow("Recently Added", in: app)
        openLongSaga()

        let tab = seasons.buttons["Season 3"]
        let episode = episodes.buttons["Chapter 3"]
        focus(tab, in: app)
        XCTAssert(episode.appears(within: 10), "Season 3's episode did not show")
        XCTAssertNotEqual(episode.value as? String, "Watched")

        longPressAndChoose("Mark Season Watched")
        XCTAssert(waitUntil(episode.value as? String == "Watched", timeout: 5), "the episode did not show as watched")
        snapshot("season-marked-watched")
        let watched = try await server.isPlayed("Episode", named: "Chapter 3", in: "Long Saga")
        XCTAssert(watched, "the server did not mark the season's episode watched")

        focus(tab, in: app)
        longPressAndChoose("Mark Season Unwatched")
        XCTAssert(waitUntil(episode.value as? String != "Watched", timeout: 5), "the episode still shows as watched")
        let unwatched = try await server.isPlayed("Episode", named: "Chapter 3", in: "Long Saga")
        XCTAssertFalse(unwatched, "the server still has the episode watched")
    }

    /// Mark Watched on a show asks first, then marks every season; Mark Unwatched undoes it.
    func testMarkWholeShowWatched() async throws {
        let server = server!
        addTeardownBlock {
            // Back to up.sh's seed: only the first episode watched.
            try await server.setPlayed(false, "Series", named: "Long Saga")
            try await server.setPlayed(true, "Episode", named: "Chapter 1", in: "Long Saga")
        }
        launchSignedIn(app, to: server)
        homeRow("Recently Added", in: app)
        openLongSaga()

        let button = app.buttons["details.watched"]
        select(button, in: app)
        let confirm = app.buttons["Mark Every Episode Watched"]
        XCTAssert(confirm.appears(within: 5), "marking a whole show did not ask first")
        snapshot("show-confirm")
        select(confirm, in: app)
        XCTAssert(waitUntil(button.label.contains("Mark Unwatched"), timeout: 5), "the show did not show as watched")
        focus(seasons.buttons["Season 12: An Exceptionally Long Season Title That Keeps Going and Going"], in: app)
        XCTAssert(waitUntil(self.episodes.buttons["Chapter 12"].value as? String == "Watched"), "Season 12's episode is not watched")
        let showWatched = try await server.isPlayed("Series", named: "Long Saga")
        XCTAssert(showWatched, "the server did not mark the show watched")

        select(button, in: app)
        select(app.buttons["Mark Every Episode Unwatched"], in: app)
        XCTAssert(waitUntil(button.label.contains("Mark Watched"), timeout: 5), "the show did not show as unwatched")
        let firstWatched = try await server.isPlayed("Episode", named: "Chapter 1", in: "Long Saga")
        XCTAssertFalse(firstWatched, "the server still has an episode watched")
    }

    /// Test Pattern's trailer file plays in the app's player. HDR Demo's YouTube trailer gets no
    /// button, because the simulator has no YouTube app to open it in.
    func testTrailerPlaysTheServersTrailerFile() throws {
        launchSignedIn(app, to: server)
        homeRow("Recently Added", in: app)
        let movies = openGrid("Movies", in: app)

        select(movies.cells["HDR Demo"], in: app)
        XCTAssert(waitUntil(app.staticTexts["details.title"].label == "HDR Demo"), "HDR Demo did not open")
        XCTAssert(app.staticTexts["details.badge.4K"].appears(within: 10), "HDR Demo's details never loaded")
        XCTAssertFalse(app.buttons["details.trailer"].exists, "a YouTube trailer with no YouTube app should have no button")
        remote.press(.menu)
        XCTAssert(waitUntil(movies.cells["HDR Demo"].hasFocus), "Menu did not return to the grid")

        select(movies.cells["Test Pattern"], in: app)
        let trailer = app.buttons["details.trailer"]
        XCTAssert(trailer.appears(within: 10), "Test Pattern has no Trailer button")
        focus(trailer, in: app)
        snapshot("trailer-button")
        remote.press(.select)
        expectPlayer(playing: "Test Pattern · Trailer", in: app)
        snapshot("trailer-playing")
        leavePlayer(returningTo: trailer, in: app)
    }

    private func openLongSaga() {
        let shows = openGrid("Shows", in: app)
        select(shows.cells["Long Saga"], in: app)
        XCTAssert(waitUntil(self.app.staticTexts["details.title"].label == "Long Saga"), "Long Saga did not open")
        XCTAssert(seasons.appears(within: 10), "Long Saga has no season tabs")
    }

    /// Holds Select on the focused element and picks `action` from its menu.
    private func longPressAndChoose(_ action: String) {
        remote.press(.select, forDuration: 1.5)
        let button = app.buttons[action]
        XCTAssert(button.appears(within: 5), "the long-press menu has no \(action)")
        select(button, in: app)
    }
}
