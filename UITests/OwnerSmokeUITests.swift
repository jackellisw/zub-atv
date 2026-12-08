import XCTest

/// Read-only smoke against the owner's own Jellyfin. Run through scripts/owner-smoke.sh,
/// which passes `ZEN_OWNER_ENV`, the path of a file with OWNER_JELLYFIN_URL, _USER and
/// _PASSWORD. It signs in once, then only moves focus and opens pages: it never presses
/// Select on a details page (Play, Resume, Mark Watched) and never opens Settings' buttons.
@MainActor
final class OwnerSmokeUITests: XCTestCase {
    func testSignInSyncThenBrowse() throws {
        let server = try Self.ownerServer()
        let app = XCUIApplication()
        app.launchArguments = ["-frame-log"]
        app.launch()
        signInWithPassword(to: server, in: app)
        let signedIn = Date()
        XCTAssert(app.tabBars.buttons["Home"].waitForExistence(timeout: 30), "sign-in never finished")

        // The first full sync: Settings reads "Synced …" once every library has synced.
        let settings = app.tabBars.buttons["Settings"]
        focus(settings, in: app)
        let synced = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Synced'")).firstMatch
        XCTAssert(synced.waitForExistence(timeout: 180), "the first sync did not finish in 3 minutes")
        print("owner-smoke: sign-in to sync finished \(String(format: "%.1f", Date().timeIntervalSince(signedIn))) s")
        // No screenshot here: Settings shows the server's address.

        let libraries = app.tabBars.buttons.allElementsBoundByIndex.map(\.label)
            .filter { !["Home", "Discover", "Search", "Settings"].contains($0) }
        print("owner-smoke: library tabs \(libraries)")
        let movies = try XCTUnwrap(libraries.first { $0.localizedCaseInsensitiveContains("movie") || $0.localizedCaseInsensitiveContains("film") } ?? libraries.first)
        let shows = try XCTUnwrap(libraries.first { $0 != movies && ["show", "tv", "series"].contains(where: $0.localizedCaseInsensitiveContains) } ?? libraries.dropFirst().first)

        focus(app.tabBars.buttons["Home"], in: app)
        XCTAssert(app.otherElements["home.Recently Added"].waitForExistence(timeout: 15), "Home has no Recently Added")
        remote.press(.down)
        settle()
        snapshot("owner-home")
        remote.press(.down)
        remote.press(.down)
        settle()
        snapshot("owner-home-library-rows")

        // Movies: hold Down for about 5 s, then open the movie focus rests on.
        let movieGrid = app.collectionViews["grid.\(movies)"]
        openTab(movies, showing: movieGrid, in: app)
        print("owner-smoke: \(movies) grid count \(app.staticTexts["grid.count"].label)")
        focus(movieGrid.cells.firstMatch, in: app)
        settle()
        snapshot("owner-movies-grid-top")
        remote.press(.down, forDuration: 5)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        snapshot("owner-movies-grid-scrolled-raw")
        settle()
        snapshot("owner-movies-grid-scrolled")
        RunLoop.current.run(until: Date().addingTimeInterval(10))
        snapshot("owner-movies-grid-scrolled-12s")
        openFocusedCell(of: movieGrid, in: app)
        snapshot("owner-movie-details")
        remote.press(.menu)
        XCTAssert(movieGrid.waitForExistence(timeout: 5))
        // Back to the top row, so the tab bar is a few presses away.
        remote.press(.up, forDuration: 6)

        // Shows: a show a few cells in, its details page, then its season tabs.
        let showGrid = app.collectionViews["grid.\(shows)"]
        openTab(shows, showing: showGrid, in: app)
        print("owner-smoke: \(shows) grid count \(app.staticTexts["grid.count"].label)")
        focus(showGrid.cells.firstMatch, in: app)
        remote.press(.right)
        remote.press(.right)
        settle()
        snapshot("owner-shows-grid")
        openFocusedCell(of: showGrid, in: app)
        snapshot("owner-show-details")
        let seasons = app.otherElements["details.episodes"]
        if seasons.waitForExistence(timeout: 5) {
            focus(seasons.buttons.firstMatch, in: app)
            settle()
            snapshot("owner-show-seasons")
        } else {
            print("owner-smoke: the show has no seasons in the cache")
        }

        // A later session with the cache warm: the grid scrolls with posters on disk.
        app.terminate()
        app.launch()
        XCTAssert(app.tabBars.buttons[movies].waitForExistence(timeout: 15))
        openTab(movies, showing: movieGrid, in: app)
        focus(movieGrid.cells.firstMatch, in: app)
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        for _ in 0..<3 {
            remote.press(.down, forDuration: 4)
            remote.press(.up, forDuration: 4)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(3))
    }

    /// Select on the grid cell that has focus, then wait for its details page.
    /// Select is only ever pressed here with focus checked to be on a grid cell.
    private func openFocusedCell(of grid: XCUIElement, in app: XCUIApplication) {
        let cell = grid.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        XCTAssert(waitUntil(cell.exists, timeout: 5), "no grid cell has focus")
        let name = cell.label
        remote.press(.select)
        // Mark Watched is on every details page; the title can be a logo image that
        // XCUITest does not find by its identifier.
        XCTAssert(app.buttons["details.watched"].waitForExistence(timeout: 10), "details for \(name) did not open")
        print("owner-smoke: opened \(name)")
        settle()
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(2))
    }

    /// The owner's server from the file `ZEN_OWNER_ENV` names, read at run time so
    /// nothing about it is built into the test bundle.
    private static func ownerServer() throws -> TestServer {
        guard let path = ProcessInfo.processInfo.environment["ZEN_OWNER_ENV"] else {
            throw XCTSkip("run through scripts/owner-smoke.sh, which passes ZEN_OWNER_ENV")
        }
        var values: [String: String] = [:]
        for line in try String(contentsOfFile: path, encoding: .utf8).split(whereSeparator: \.isNewline) {
            var line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line.removeFirst(7) }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let value = line[line.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            values[String(line[..<equals])] = value
        }
        guard let url = values["OWNER_JELLYFIN_URL"], let user = values["OWNER_JELLYFIN_USER"],
              let password = values["OWNER_JELLYFIN_PASSWORD"] else {
            throw XCTSkip("\(path) lacks OWNER_JELLYFIN_URL, _USER or _PASSWORD")
        }
        return TestServer(kind: .jellyfin, url: url, user: user, password: password, userID: nil, token: nil)
    }
}
