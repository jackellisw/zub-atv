import XCTest

/// The details page's season picker, watched-state actions and Trailer button against the local
/// test server. Long Saga (make-media.sh) has Specials and 16 seasons of one episode each, some
/// with long names; Test Pattern has a trailer file beside it; HDR Demo's only trailer is on
/// YouTube, which no simulator has an app for. Each test starts signed in with the look reset.
@MainActor
final class DetailsActionsUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!
    private var seasons: XCUIElement { app.descendants(matching: .any)["details.seasons"] }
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
            go(to: "Settings", showing: app.buttons["look.customize"])
            select(app.buttons["look.preset.\(preset)"], in: app)
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            openLongSaga()
            XCTAssert(waitUntil(self.app.buttons["details.play"].hasFocus), "\(preset): the page did not open on Play")

            // One line high: no taller than Season 1's tab, and only a little shorter where a long name shrank.
            let tabs = seasons.buttons.allElementsBoundByIndex
            XCTAssertEqual(tabs.count, 17, "\(preset): expected Specials and 16 seasons")
            let oneLine = try XCTUnwrap(tabs.first { $0.label == "Season 1" }).frame.height
            for tab in tabs {
                XCTAssertLessThanOrEqual(tab.frame.height, oneLine + 1, "\(preset): \(tab.label) is taller than one line")
                XCTAssertGreaterThanOrEqual(tab.frame.height, oneLine * 0.8, "\(preset): \(tab.label) shrank too far")
                XCTAssertLessThan(tab.frame.width, 620, "\(preset): \(tab.label) is wider than a tab may be")
            }
            // The row starts at the season Play is in (S2, after up.sh's seed), so Down, past the
            // round buttons under Play, lands there.
            remote.press(.down)
            remote.press(.down)
            let next = seasons.buttons["Season 2: The Long Name of the Arc"]
            XCTAssert(waitUntil(next.hasFocus), "\(preset): Down did not land on the next episode's season")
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
        confirm("Mark Every Episode Watched")
        XCTAssert(waitUntil(button.label.contains("Mark Unwatched"), timeout: 5), "the show did not show as watched")
        focus(seasons.buttons["Season 12: An Exceptionally Long Season Title That Keeps Going and Going"], in: app)
        XCTAssert(waitUntil(self.episodes.buttons["Chapter 12"].value as? String == "Watched"), "Season 12's episode is not watched")
        let showWatched = try await server.isPlayed("Series", named: "Long Saga")
        XCTAssert(showWatched, "the server did not mark the show watched")

        select(button, in: app)
        confirm("Mark Every Episode Unwatched")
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

    /// Long Saga's details, through the Shows page's full grid, by tab bar or side menu.
    private func openLongSaga() {
        let all = app.buttons["library.Shows.all"]
        let shows = app.collectionViews["grid.Shows"]
        // The tab may still show the grid from the last visit.
        go(to: "Shows") { all.exists || shows.exists }
        if !shows.exists {
            select(all, in: app)
            XCTAssert(shows.appears(within: 10), "All did not open the Shows grid")
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        select(shows.cells["Long Saga"], in: app)
        XCTAssert(waitUntil(self.app.staticTexts["details.title"].label == "Long Saga"), "Long Saga did not open")
        XCTAssert(seasons.appears(within: 10), "Long Saga has no season tabs")
    }

    /// Opens a section through the tab bar, or through the side menu the Netflix and Max looks use.
    private func go(to section: String, until shown: () -> Bool) {
        let sidebar = app.collectionViews["Sidebar"]
        guard sidebar.exists else {
            focus(app.tabBars.buttons[section], in: app)
            XCTAssert(waitUntil(shown(), timeout: 5), "tab \(section) did not open")
            remote.press(.down)
            return
        }
        let menuFocused = { sidebar.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists }
        for _ in 0..<6 where !menuFocused() {
            remote.press(.menu)
            _ = waitUntil(menuFocused(), timeout: 2)
        }
        select(sidebar.cells.containing(NSPredicate(format: "label == %@", section)).firstMatch, in: app)
        XCTAssert(waitUntil(shown(), timeout: 10), "\(section) did not open from the side menu")
        if menuFocused() { remote.press(.right) }
    }

    private func go(to section: String, showing content: XCUIElement) {
        go(to: section) { content.exists }
    }

    /// Picks `action` in the dialog a whole-show change asks first; tvOS focuses its first action.
    private func confirm(_ action: String) {
        XCTAssert(app.buttons[action].firstMatch.appears(within: 5), "marking a whole show did not ask first")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        snapshot("confirm-" + action.lowercased().replacingOccurrences(of: " ", with: "-"))
        remote.press(.select)
    }

    /// Holds Select on the focused element and picks `action`, the menu's only item, which tvOS
    /// focuses as the menu opens.
    private func longPressAndChoose(_ action: String) {
        remote.press(.select, forDuration: 1.5)
        let item = app.descendants(matching: .any)[action]
        XCTAssert(item.appears(within: 5), "the long-press menu has no \(action); the screen has \(app.debugDescription)")
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        snapshot("menu-" + action.lowercased().replacingOccurrences(of: " ", with: "-"))
        remote.press(.select)
    }
}
