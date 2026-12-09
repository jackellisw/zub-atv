import XCTest

/// Home's hero banner against the local test servers: Jellyfin (up.sh) and Seerr
/// (seerr-up.sh). The trending test skips without Seerr; the fallback and Look tests do not
/// need it. Each test starts signed out with the look reset (`-reset`).
@MainActor
final class HeroUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!
    private var hero: XCUIElement { app.buttons["home.hero"] }
    /// The test library's movies and shows: what the banner shows with Seerr signed out.
    private static let library: Set<String> = ["Test Pattern", "Plain MP4", "HDR Demo", "Test Show", "Other Show"]

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        app.launchArguments = ["-reset"]
    }

    /// Trending titles take turns on their own; focused, left and right move instead, and
    /// Select opens the server's copy of a title the server has, the Discover page otherwise.
    /// "Plain MP4" takes the TMDB id of a trending movie for the length of the test.
    func testTrendingTitlesTakeTurnsAndOpen() async throws {
        let seerr = try await SeerrTestServer.ready()
        let trending = try await seerr.trendingWithBackdrops()
        let banner = Array(trending.prefix(8))
        let match = try XCTUnwrap(banner.dropFirst().first { $0.isMovie }, "no trending movie after the first title")
        let server = server!
        try await server.setTMDBID(match.id, ofMovie: "Plain MP4")
        addTeardownBlock {
            try await server.setTMDBID(nil, ofMovie: "Plain MP4")
            try await seerr.clearRequests(movie: match.id)
        }
        // What the banner should show, in order: the server's name for the title it has.
        let expected = banner.map { $0.id == match.id && $0.isMovie ? "Plain MP4" : $0.title }

        app.launch()
        signInWithPassword(to: server, in: app)

        // Signed out of Seerr, the banner shows the library's newest titles.
        XCTAssert(hero.waitForExistence(timeout: 10), "no hero banner on Home")
        XCTAssert(waitUntil(Self.library.contains(self.hero.label), timeout: 30), "signed out of Seerr, the banner shows \(hero.label)")
        settle()
        snapshot("hero-library")

        signInToSeerr(seerr)
        showHome()
        XCTAssert(waitUntil(self.hero.label == expected[0], timeout: 30), "the banner should lead with \(expected[0]), shows \(hero.label)")
        XCTAssertEqual(hero.value as? String, "1 of \(expected.count)")
        settle()
        snapshot("hero")

        // Unfocused, it moves on by itself.
        XCTAssert(waitUntil(self.hero.label == expected[1], timeout: 12), "the banner did not move on to \(expected[1]); shows \(hero.label)")
        snapshot("hero-advanced")

        // Focused, it holds still; right and left move it.
        remote.press(.down)
        XCTAssert(waitUntil(self.hero.hasFocus, timeout: 5), "Down from the tab bar should focus the banner")
        let held = hero.label
        try await Task.sleep(for: .seconds(10))
        XCTAssertEqual(hero.label, held, "the banner moved on while focused")
        let at = try XCTUnwrap(expected.firstIndex(of: held))
        remote.press(.right)
        XCTAssert(waitUntil(self.hero.label == expected[(at + 1) % expected.count], timeout: 3), "right should show the next title, shows \(hero.label)")
        settle()
        snapshot("hero-focused")
        remote.press(.left)
        XCTAssert(waitUntil(self.hero.label == held, timeout: 3), "left should go back to \(held), shows \(hero.label)")

        // The title the server has: "In Library", and Select opens the server's details page.
        turn(to: "Plain MP4", in: expected)
        XCTAssert((hero.value as? String ?? "").hasPrefix("In Library"), "the server's title should say In Library, says \(hero.value ?? "")")
        settle()
        snapshot("hero-in-library")
        remote.press(.select)
        let details = app.descendants(matching: .any)["details.title"]
        XCTAssert(waitUntil(details.exists && details.label == "Plain MP4"), "Select should open the server's details page")
        settle()
        snapshot("hero-library-details")
        remote.press(.menu)
        XCTAssert(waitUntil(self.hero.hasFocus, timeout: 5), "Menu should return to the banner")

        // A title the server lacks opens its Discover page.
        let elsewhere = try XCTUnwrap(expected.first { $0 != "Plain MP4" })
        turn(to: elsewhere, in: expected)
        remote.press(.select)
        let name = app.staticTexts["title.name"]
        XCTAssert(name.waitForExistence(timeout: 15), "Select should open the Discover title page")
        XCTAssertEqual(name.label, elsewhere)
        settle()
        snapshot("hero-discover-title")
        remote.press(.menu)
        XCTAssert(waitUntil(self.hero.hasFocus, timeout: 5), "Menu should return to the banner")

        // Down moves into the rows, and the banner scrolls away.
        let top = hero.frame.minY
        remote.press(.down)
        XCTAssert(waitUntil(!self.hero.hasFocus, timeout: 3), "Down should leave the banner for the rows")
        settle()
        let landed = focused(in: app)?.frame ?? .zero
        XCTAssertLessThan(landed.minX, 200, "Down should land on the row's first card, landed at \(landed)")
        XCTAssertLessThan(hero.exists ? hero.frame.minY : -.infinity, top - 50, "the banner should scroll up out of the way")
        snapshot("hero-scrolled")

        // Up comes back to the banner and to the top of Home, where the tab bar shows.
        remote.press(.up)
        XCTAssert(waitUntil(self.hero.hasFocus, timeout: 3), "Up should come back to the banner")
        XCTAssert(waitUntil(abs(self.hero.frame.minY - top) < 2, timeout: 3), "Home should scroll back to the top, banner at \(hero.frame.minY) not \(top)")

        // Signing out of Seerr brings the library's titles back.
        openTab("Settings", showing: app.buttons["seerr.signOut"], in: app)
        select(app.buttons["seerr.signOut"], in: app)
        XCTAssert(app.buttons["seerr.signIn"].waitForExistence(timeout: 10), "Seerr did not sign out")
        backToTabBar("Settings")
        showHome()
        XCTAssert(waitUntil(Self.library.contains(self.hero.label), timeout: 30), "signed out of Seerr, the banner shows \(hero.label)")
    }

    /// The banner is a Home row like the others: first in Look's list, and hidden from there.
    func testHidingTheBannerInLook() throws {
        app.launch()
        signInWithPassword(to: server, in: app)
        XCTAssert(hero.waitForExistence(timeout: 30), "no hero banner on Home")

        openTab("Settings", showing: app.buttons["look.customize"], in: app)
        select(app.buttons["look.customize"], in: app)
        let row = app.buttons["look.row.Featured"]
        XCTAssert(row.waitForExistence(timeout: 5), "Look lists no Featured row")
        XCTAssertLessThan(row.frame.minY, app.buttons["look.row.Continue Watching"].frame.minY, "Featured should lead the rows")
        select(row, in: app)
        XCTAssert(waitUntil(row.value as? String == "Hidden"), "Featured did not hide")
        settle()
        snapshot("hero-look-hidden")
        remote.press(.menu)

        focus(app.tabBars.buttons["Home"], in: app)
        XCTAssert(app.otherElements["home.Next Up"].waitForExistence(timeout: 15), "Home never showed Next Up")
        settle()
        XCTAssertFalse(hero.exists, "the hidden banner still shows")
        snapshot("hero-hidden-home")
    }

    // MARK: Steps

    /// Moves focus to the Home tab without going into it, so the banner is unfocused.
    private func showHome() {
        focus(app.tabBars.buttons["Home"], in: app)
        XCTAssert(hero.waitForExistence(timeout: 10), "no hero banner on Home")
    }

    /// Presses right until the focused banner shows `title`.
    private func turn(to title: String, in expected: [String]) {
        for _ in expected where hero.label != title {
            remote.press(.right)
            _ = waitUntil(self.hero.label == title, timeout: 2)
        }
        XCTAssertEqual(hero.label, title)
    }

    /// Seerr through Quick Connect, approved by the app's own Jellyfin session.
    private func signInToSeerr(_ seerr: SeerrTestServer) {
        openTab("Settings", showing: app.textFields["seerr.address"], in: app)
        select(app.buttons["seerr.signIn"], in: app)
        XCTAssert(app.staticTexts["seerr.status"].waitForExistence(timeout: 30), "Seerr Quick Connect never signed in")
        backToTabBar("Settings")
    }

    /// Menu takes focus from a tab's content back up to the tab bar.
    private func backToTabBar(_ tab: String) {
        let button = app.tabBars.buttons[tab]
        for _ in 0..<3 where !button.hasFocus {
            remote.press(.menu)
            _ = waitUntil(button.hasFocus, timeout: 2)
        }
        XCTAssert(button.hasFocus, "Menu did not return to the tab bar")
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }
}

extension SeerrTestServer {
    struct Trending {
        let id: Int
        let title: String
        let isMovie: Bool
    }

    /// Page 1 of Seerr's trending list, movies and shows that have a backdrop, in order:
    /// the titles the hero banner takes.
    func trendingWithBackdrops() async throws -> [Trending] {
        let (data, _) = try await signedIn().data(from: URL(string: url + "/api/v1/discover/trending?page=1")!)
        let results = try XCTUnwrap((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["results"] as? [[String: Any]])
        return results.compactMap { result in
            guard let type = result["mediaType"] as? String, ["movie", "tv"].contains(type), result["backdropPath"] is String,
                  let id = result["id"] as? Int, let title = (result["title"] ?? result["name"]) as? String
            else { return nil }
            return Trending(id: id, title: title, isMovie: type == "movie")
        }
    }
}
