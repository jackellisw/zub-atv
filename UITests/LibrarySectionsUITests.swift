import XCTest

/// A library tab's sectioned page and the A–Z rail on its full grid. The page needs the main
/// Jellyfin (up.sh) and Seerr (seerr-up.sh); the rail needs the 425-movie server (bulk-up.sh).
/// Each test skips without its server.
@MainActor
final class LibrarySectionsUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-reset"]
    }

    func testMoviesAndShowsPages() async throws {
        let server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        _ = try await SeerrTestServer.ready()
        launchSignedIn(app, to: server)
        homeRow("Recently Added", in: app)

        // Signed out of Seerr: the library's own rows and All, no TMDB rows.
        openTab("Movies", showing: app.buttons["library.Movies.all"], in: app)
        XCTAssert(row("Movies", "Recently Added").appears(within: 10), "no Recently Added on the Movies page")
        XCTAssert(app.buttons["library.Movies.allRow"].exists, "no All Movies row")
        XCTAssertFalse(row("Movies", "Trending").exists, "TMDB rows need Seerr")

        signInToSeerr()

        // Movies: Recently Added, then TMDB's rows for movies, ending with All Movies.
        openTab("Movies", showing: row("Movies", "Recently Added"), in: app)
        XCTAssert(row("Movies", "Trending").appears(within: 20), "Trending never loaded on the Movies page")
        XCTAssertLessThan(row("Movies", "Recently Added").frame.minY, row("Movies", "Trending").frame.minY)
        XCTAssert(row("Movies", "Trending").buttons.firstMatch.appears(within: 10))
        settle()
        snapshot("sections-movies")

        // Further down, at least one streaming service's row.
        let provider = app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH 'library.Movies.Popular on '")).firstMatch
        let deadline = Date().addingTimeInterval(30)
        while !provider.exists, Date() < deadline {
            remote.press(.down)
            _ = waitUntil(provider.exists, timeout: 1.5)
        }
        XCTAssert(provider.exists, "no Popular on … row on the Movies page")
        focus(provider.buttons.firstMatch, in: app)
        settle()
        snapshot("sections-provider-row")
        // A provider's poster opens a title page: the server's copy, or the Discover title page.
        remote.press(.select)
        let opened = app.staticTexts["title.name"]
        let details = app.descendants(matching: .any)["details.title"]
        XCTAssert(waitUntil(opened.exists || details.exists), "a provider poster did not open its title")
        remote.press(.menu)

        // Shows: the same rows for TV.
        openTab("Shows", showing: app.buttons["library.Shows.all"], in: app)
        XCTAssert(row("Shows", "Trending").appears(within: 20), "Trending never loaded on the Shows page")
        XCTAssert(row("Shows", "Trending").buttons.firstMatch.appears(within: 10))
        settle()
        snapshot("sections-shows")

        // All Movies, top right, opens the full grid.
        let grid = openGrid("Movies", in: app)
        XCTAssert(grid.cells["Test Pattern"].appears(within: 10), "the grid should list Test Pattern")
    }

    func testRailJumpsTheGridByLetter() async throws {
        guard let server = Self.bulkServer else {
            throw XCTSkip("no 425-movie server; run scripts/test-server/bulk-up.sh")
        }
        let firsts = try await Self.firstTitleByLetter(on: server)
        launchSignedIn(app, to: server)
        XCTAssert(app.tabBars.buttons["Movies"].appears(within: 30))
        let grid = openGrid("Movies", in: app)
        XCTAssert(waitUntil(app.staticTexts["grid.count"].label == "425", timeout: 120), "sync never reached 425 movies")

        // Right from the last column of the first row lands on the rail at that title's letter.
        let first = grid.cells.element(boundBy: 0)
        focus(first, in: app)
        let firstLetter = try XCTUnwrap(first.label.first.map { String($0).uppercased() })
        for _ in 0..<10 where !(focusedID?.hasPrefix("rail.") ?? false) { remote.press(.right) }
        XCTAssertEqual(focusedID, "rail.\(firstLetter)", "Right from the last column should focus the rail at \(firstLetter)")

        // Down the rail: each letter scrolls the grid to its first title while focus stays on the rail.
        let letters = firsts.keys.sorted()
        let start = try XCTUnwrap(letters.firstIndex(of: firstLetter))
        var letter = firstLetter
        for next in letters[(start + 1)...].prefix(6) {
            remote.press(.down)
            XCTAssert(waitUntil(self.focusedID == "rail.\(next)", timeout: 3), "the rail should move to \(next), focus is on \(focusedID ?? "nothing")")
            let title = grid.cells[firsts[next]!]
            XCTAssert(waitUntil(title.exists && self.app.frame.contains(title.frame), timeout: 3), "\(firsts[next]!) should be on screen for \(next)")
            letter = next
        }
        settle()
        snapshot("sections-grid-rail")

        // Left goes to the first title of that letter.
        remote.press(.left)
        XCTAssert(waitUntil(grid.cells[firsts[letter]!].hasFocus, timeout: 3), "Left should focus \(firsts[letter]!), focus is on \(focused(in: app)?.label ?? "nothing")")

        // Select on a letter does too, here the last one.
        for _ in 0..<10 where !(focusedID?.hasPrefix("rail.") ?? false) { remote.press(.right) }
        XCTAssertEqual(focusedID, "rail.\(letter)", "back on the rail at the focused title's letter")
        let last = try XCTUnwrap(letters.last)
        for _ in 0..<letters.count where focusedID != "rail.\(last)" { remote.press(.down) }
        XCTAssertEqual(focusedID, "rail.\(last)")
        remote.press(.select)
        XCTAssert(waitUntil(grid.cells[firsts[last]!].hasFocus, timeout: 3), "Select should focus \(firsts[last]!)")

        // Up the rail to the first letter is the way back to the top of the grid.
        for _ in 0..<10 where !(focusedID?.hasPrefix("rail.") ?? false) { remote.press(.right) }
        for _ in 0..<letters.count where focusedID != "rail.\(letters[0])" { remote.press(.up) }
        remote.press(.select)
        XCTAssert(waitUntil(grid.cells[firsts[letters[0]]!].hasFocus, timeout: 3), "Select should focus \(firsts[letters[0]]!)")

        // Sorted by date added, there is no rail.
        focus(app.buttons["Date Added"], in: app)
        remote.press(.select)
        XCTAssert(waitUntil(!self.app.buttons["rail.\(last)"].exists, timeout: 5), "the rail should go when the grid is not sorted by name")
    }

    // MARK: Steps

    private var focusedID: String? { focused(in: app)?.identifier }

    private func row(_ library: String, _ title: String) -> XCUIElement {
        app.otherElements["library.\(library).\(title)"]
    }

    /// Settings → Requests, Quick Connect approved by the app's own Jellyfin session.
    private func signInToSeerr() {
        openTab("Settings", showing: app.textFields["seerr.address"], in: app)
        select(app.buttons["seerr.signIn"], in: app)
        XCTAssert(app.staticTexts["seerr.status"].appears(within: 30), "Seerr never signed in")
        XCTAssert(app.buttons["seerr.region"].appears(within: 5), "no streaming region in Settings → Requests")
        XCTAssert(app.buttons["seerr.region"].label.contains("United Kingdom"), "the region should start as the UK, reads \(app.buttons["seerr.region"].label)")
        let settings = app.tabBars.buttons["Settings"]
        for _ in 0..<3 where !settings.hasFocus {
            remote.press(.menu)
            _ = waitUntil(settings.hasFocus, timeout: 2)
        }
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }

    /// The bulk server from the environment (scripts/perf-ui.sh) or from the .env bulk-up.sh writes.
    private static var bulkServer: TestServer? {
        if let server = TestServer.bulk { return server }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        guard let text = try? String(contentsOf: root.appending(path: "scripts/test-server/bulk/.env"), encoding: .utf8) else { return nil }
        let env = Dictionary(text.split(separator: "\n").compactMap { line -> (String, String)? in
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }, uniquingKeysWith: { $1 })
        guard let url = env["JELLYFIN_URL"], let user = env["JELLYFIN_USER"], let password = env["JELLYFIN_PASSWORD"] else { return nil }
        return TestServer(
            kind: .jellyfin, url: url, user: user, password: password, userID: env["JELLYFIN_USER_ID"], token: env["JELLYFIN_TOKEN"],
            serverID: env["JELLYFIN_SERVER_ID"], serverName: env["JELLYFIN_SERVER_NAME"]
        )
    }

    /// Each first letter's first movie by sort name, as the server sorts them.
    private static func firstTitleByLetter(on server: TestServer) async throws -> [String: String] {
        let client = "MediaBrowser Client=\"Zen UI tests\", Device=\"tests\", DeviceId=\"zen-ui-tests\", Version=\"1\""
        var signIn = URLRequest(url: URL(string: server.url + "/Users/AuthenticateByName")!)
        signIn.httpMethod = "POST"
        signIn.setValue(client, forHTTPHeaderField: "Authorization")
        signIn.setValue("application/json", forHTTPHeaderField: "Content-Type")
        signIn.httpBody = try JSONSerialization.data(withJSONObject: ["Username": server.user, "Pw": server.password])
        let auth = try JSONSerialization.jsonObject(with: try await URLSession.shared.data(for: signIn).0) as? [String: Any]
        let token = try XCTUnwrap(auth?["AccessToken"] as? String)
        let user = try XCTUnwrap((auth?["User"] as? [String: Any])?["Id"] as? String)
        var list = URLRequest(url: URL(string: server.url + "/Items?userId=\(user)&recursive=true&includeItemTypes=Movie&sortBy=SortName&fields=SortName")!)
        list.setValue(client + ", Token=\"\(token)\"", forHTTPHeaderField: "Authorization")
        let items = (try JSONSerialization.jsonObject(with: try await URLSession.shared.data(for: list).0) as? [String: Any])?["Items"] as? [[String: Any]] ?? []
        var firsts: [String: String] = [:]
        for item in items {
            guard let name = item["Name"] as? String, let sortName = item["SortName"] as? String, let first = sortName.first else { continue }
            let letter = first.isLetter ? String(first).uppercased() : "#"
            if firsts[letter] == nil { firsts[letter] = name }
        }
        return firsts
    }
}
