import XCTest

/// Seerr sign-in, addons, Discover, Search and addon playback against the local test
/// servers: Jellyfin (up.sh), Seerr (seerr-up.sh) and the fake Stremio addon
/// (fake-addon.py, which scripts/ui-test.sh starts). Skips when Seerr is not up.
@MainActor
final class DiscoverUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!
    private var seerr: SeerrTestServer!
    private static let bunny = 10378 // TMDB id of Big Buck Bunny, which the fake addon streams

    override func setUp() async throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        seerr = try await SeerrTestServer.ready()
        try await SeerrTestServer.requireAddon()
        // Request starts from scratch, and a run leaves no request behind.
        try await seerr.clearRequests(movie: Self.bunny)
        let seerr = seerr!
        addTeardownBlock { try await seerr.clearRequests(movie: Self.bunny) }
        app.launchArguments = ["-reset"]
    }

    func testDiscoverSearchAndAddonMovie() throws {
        signInEverywhere()

        // Discover: TMDB rows; a title the server lacks opens the TMDB title page.
        openTab("Discover", showing: app.otherElements["discover.Trending"], in: app)
        XCTAssert(app.otherElements["discover.Popular Movies"].waitForExistence(timeout: 20), "Popular Movies never loaded")
        settle()
        snapshot("discover")
        select(app.otherElements["discover.Popular Movies"].buttons.firstMatch, in: app)
        XCTAssert(app.staticTexts["title.name"].waitForExistence(timeout: 15), "the title page did not open")
        XCTAssert(waitUntil(!self.app.staticTexts["Finding streams…"].exists), "the addon lookup never finished")
        settle()
        snapshot("discover-title")
        remote.press(.menu)

        // Search: the library first, from the cache.
        let field = openSearch()
        search("Test", in: field)
        let library = app.otherElements["search.library"]
        XCTAssert(library.waitForExistence(timeout: 5), "no In your library section for Test")
        XCTAssert(library.buttons["Test Pattern"].exists, "Test Pattern missing from the library results")
        let elsewhere = app.otherElements["search.elsewhere"]
        if elsewhere.waitForExistence(timeout: 10) {
            XCTAssertLessThan(library.frame.minY, elsewhere.frame.minY, "the library section should come first")
        }
        settle()
        snapshot("search-library")

        // Then a title the server lacks, from Seerr.
        search("Big Buck Bunny", in: field)
        // TMDB also lists a posterless stub of the same name after the film.
        let bunny = elsewhere.buttons["Big Buck Bunny"].firstMatch
        XCTAssert(bunny.waitForExistence(timeout: 15), "Big Buck Bunny not under Not in your library")
        XCTAssertFalse(library.exists, "nothing in the library matches Big Buck Bunny")
        settle()
        snapshot("search-elsewhere")
        select(bunny, in: app)

        // Its title page: Play from the addon, Sources, Request.
        let play = app.buttons["title.play"]
        XCTAssert(play.waitForExistence(timeout: 20), "no Play: the fake addon's streams did not arrive")
        XCTAssertEqual(app.staticTexts["title.name"].label, "Big Buck Bunny")
        XCTAssert(waitUntil(play.hasFocus), "Play should take focus once streams arrive")
        settle()
        snapshot("title-movie")
        remote.press(.select)
        expectPlayer(playing: "Big Buck Bunny")
        snapshot("addon-player")
        leavePlayer(returningTo: play)
        XCTAssert(waitUntil(play.label.hasPrefix("Resume")), "Play should offer to resume, got \(play.label)")

        select(app.buttons["title.sources"], in: app)
        let sources = app.descendants(matching: .any)["sources.list"]
        XCTAssert(sources.waitForExistence(timeout: 5), "Sources did not open")
        XCTAssertEqual(sources.buttons.count, 3, "expected the fake addon's three streams")
        XCTAssert(sources.buttons.element(boundBy: 0).label.contains("1080p"), "first source: \(sources.buttons.element(boundBy: 0).label)")
        XCTAssert(sources.buttons.element(boundBy: 1).label.contains("2160p"), "second source: \(sources.buttons.element(boundBy: 1).label)")
        XCTAssert(sources.buttons.element(boundBy: 0).label.contains("Zen Test Addon"))
        settle()
        snapshot("sources")
        // Picking a source plays it; closing the player comes back to the list.
        let third = sources.buttons.element(boundBy: 2)
        select(third, in: app)
        expectPlayer(playing: "Big Buck Bunny")
        leavePlayer(returningTo: third)
        remote.press(.menu)
        let sourcesButton = app.buttons["title.sources"]
        XCTAssert(waitUntil(sourcesButton.exists && sourcesButton.hasFocus), "Menu should go back from Sources to the title page")

        // One press requests the movie; the badge takes the Request button's place.
        let badge = app.descendants(matching: .any)["title.badge"]
        XCTAssertFalse(badge.exists, "Big Buck Bunny should start unrequested")
        select(app.buttons["title.request"], in: app)
        XCTAssert(badge.waitForExistence(timeout: 15), "no status badge after requesting")
        XCTAssert(["Requested", "Processing"].contains(badge.label), "badge reads \(badge.label)")
        XCTAssertFalse(app.buttons["title.request"].exists, "Request should go once requested")
        settle()
        snapshot("title-requested")
    }

    func testShowEpisodeFromAddon() throws {
        signInEverywhere()
        let field = openSearch()
        search("Breaking Bad", in: field)
        select(app.otherElements["search.elsewhere"].buttons["Breaking Bad"].firstMatch, in: app)

        let play = app.buttons["title.play"]
        XCTAssert(play.waitForExistence(timeout: 20), "no Play for the first episode")
        XCTAssert(play.label.contains("S1 E1"), "Play should start at S1 E1, got \(play.label)")
        let episodes = app.otherElements["title.episodes"]
        XCTAssert(episodes.buttons["Pilot"].waitForExistence(timeout: 15), "the season 1 episodes did not load")
        focus(episodes.buttons["Cat's in the Bag..."], in: app)
        settle()
        snapshot("title-show")

        // Selecting an episode plays it as tt0903747:1:2.
        remote.press(.select)
        expectPlayer(playing: "S1 E2")
        snapshot("addon-episode-player")
        for _ in 0..<4 where app.descendants(matching: .any)["player.transport"].exists {
            remote.press(.menu)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        XCTAssert(waitUntil(play.label.contains("S1 E2")), "Play should follow the episode just played, got \(play.label)")
    }

    // MARK: Steps

    /// Jellyfin with the password, Seerr through Quick Connect approved by the app, then the fake addon.
    private func signInEverywhere() {
        app.launch()
        signInWithPassword(to: server, in: app)
        XCTAssert(app.otherElements["home.Recently Added"].waitForExistence(timeout: 30), "Home never showed")

        openTab("Settings", showing: app.textFields["seerr.address"], in: app)
        XCTAssertEqual(app.textFields["seerr.address"].value as? String, seerr.url, "the address should start as Jellyfin's host on Seerr's port")
        select(app.buttons["seerr.signIn"], in: app)
        XCTAssert(app.staticTexts["seerr.status"].waitForExistence(timeout: 30), "Seerr Quick Connect never signed in: \(app.staticTexts["seerr.error"].exists ? app.staticTexts["seerr.error"].label : "")")
        XCTAssert(app.tabBars.buttons["Discover"].waitForExistence(timeout: 5), "no Discover tab after the Seerr sign-in")

        type(SeerrTestServer.addonURL, into: app.textFields["addons.link"], in: app)
        select(app.buttons["addons.install"], in: app)
        let row = app.descendants(matching: .any)["addon.row"]
        XCTAssert(row.waitForExistence(timeout: 15), "the addon did not install: \(app.staticTexts["addons.error"].exists ? app.staticTexts["addons.error"].label : "")")
        XCTAssert(row.label.contains("Zen Test Addon"), "addon row reads \(row.label)")
        settle()
        snapshot("settings")
    }

    /// tvOS shows the search field and its keyboard once focus moves down into the tab.
    private func openSearch() -> XCUIElement {
        focus(app.tabBars.buttons["Search"], in: app)
        // The tab's content swaps in once focus rests on its name; pressing down earlier lands in the old tab.
        XCTAssert(app.descendants(matching: .any)["search.results"].waitForExistence(timeout: 5), "the Search tab did not open")
        let keyboard = app.keyboards.firstMatch
        for _ in 0..<3 where !(keyboard.exists && keyboard.hasFocus) {
            remote.press(.down)
            _ = waitUntil(keyboard.exists && keyboard.hasFocus, timeout: 3)
        }
        XCTAssert(keyboard.hasFocus, "the search keyboard never took focus")
        return app.searchFields.firstMatch
    }

    /// Replaces the search text: the keyboard under the field has focus while results show.
    private func search(_ text: String, in field: XCUIElement) {
        if !searched.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: searched.count))
        }
        field.typeText(text)
        searched = text
    }

    private var searched = ""

    /// The player is up and playing `title`: Select shows its transport bar.
    private func expectPlayer(playing title: String, file: StaticString = #filePath, line: UInt = #line) {
        let transport = app.descendants(matching: .any)["player.transport"]
        for _ in 0..<8 {
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            if transport.exists { break }
            remote.press(.select)
        }
        XCTAssert(transport.waitForExistence(timeout: 5), "the player never showed its transport bar", file: file, line: line)
        let shown = app.descendants(matching: .any)["player.title"].label
        XCTAssert(shown.contains(title), "expected the player on \(title), got \(shown)", file: file, line: line)
    }

    private func leavePlayer(returningTo element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<4 where !(element.exists && element.hasFocus) {
            remote.press(.menu)
            _ = waitUntil(element.exists && element.hasFocus, timeout: 3)
        }
        XCTAssert(element.exists && element.hasFocus, "the player did not close back to \(element)", file: file, line: line)
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }
}

/// The local Seerr from scripts/test-server/seerr-up.sh, at SEERR_URL or Seerr's default port.
struct SeerrTestServer {
    let url: String
    static let addonURL = "http://localhost:7010/manifest.json"

    static func ready() async throws -> SeerrTestServer {
        let url = ProcessInfo.processInfo.environment["SEERR_URL"] ?? "http://localhost:5055"
        let settings = try? await URLSession.shared.data(from: URL(string: url + "/api/v1/settings/public")!).0
        let initialized = settings.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["initialized"] as? Bool
        guard initialized == true else { throw XCTSkip("no set-up Seerr at \(url); run scripts/test-server/seerr-up.sh") }
        return SeerrTestServer(url: url)
    }

    static func requireAddon() async throws {
        guard (try? await URLSession.shared.data(from: URL(string: addonURL)!)) != nil else {
            throw XCTSkip("no fake addon at \(addonURL); run scripts/test-server/fake-addon.py")
        }
    }

    /// Removes a movie's requests as Seerr's admin, so Request starts from scratch.
    func clearRequests(movie tmdbID: Int) async throws {
        let session = URLSession(configuration: .ephemeral)
        var signIn = URLRequest(url: URL(string: url + "/api/v1/auth/jellyfin")!)
        signIn.httpMethod = "POST"
        signIn.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let server = try XCTUnwrap(TestServer.main)
        signIn.httpBody = try JSONSerialization.data(withJSONObject: ["username": server.user, "password": server.password])
        _ = try await session.data(for: signIn)
        let (data, _) = try await session.data(from: URL(string: url + "/api/v1/movie/\(tmdbID)")!)
        guard let media = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["mediaInfo"] as? [String: Any],
              let id = media["id"] as? Int else { return }
        var delete = URLRequest(url: URL(string: url + "/api/v1/media/\(id)")!)
        delete.httpMethod = "DELETE"
        _ = try await session.data(for: delete)
    }
}
