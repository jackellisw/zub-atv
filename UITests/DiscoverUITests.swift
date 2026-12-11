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
    private static let saul = 60059 // Better Call Saul, which the request sheet test requests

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
        XCTAssert(app.otherElements["discover.Popular Movies"].appears(within: 20), "Popular Movies never loaded")
        settle()
        snapshot("discover")
        // A page holds 20 titles; walking past the 20th works only once the next page is in.
        focus(app.otherElements["discover.Trending"].buttons.firstMatch, in: app)
        for _ in 0..<19 { remote.press(.right) }
        let twentieth = focused(in: app)?.label
        for _ in 0..<3 { remote.press(.right) }
        XCTAssert(waitUntil(self.focused(in: self.app)?.label != twentieth, timeout: 5), "Trending stopped at \(twentieth ?? "?"): no second page")
        select(app.otherElements["discover.Popular Movies"].buttons.firstMatch, in: app)
        XCTAssert(app.staticTexts["title.name"].appears(within: 15), "the title page did not open")
        XCTAssert(waitUntil(!self.app.staticTexts["Finding streams…"].exists), "the addon lookup never finished")
        settle()
        snapshot("discover-title")
        remote.press(.menu)

        // Search: the library first, from the cache.
        let field = openSearch()
        search("Test", in: field)
        let library = app.otherElements["search.library"]
        XCTAssert(library.appears(within: 5), "no In your library section for Test")
        XCTAssert(library.buttons["Test Pattern"].exists, "Test Pattern missing from the library results")
        let elsewhere = app.otherElements["search.elsewhere"]
        if elsewhere.appears(within: 10) {
            XCTAssertLessThan(library.frame.minY, elsewhere.frame.minY, "the library section should come first")
        }
        settle()
        snapshot("search-library")

        // Then a title the server lacks, from Seerr.
        search("Big Buck Bunny", in: field)
        // TMDB also lists a posterless stub of the same name after the film.
        let bunny = elsewhere.buttons["Big Buck Bunny"].firstMatch
        XCTAssert(bunny.appears(within: 15), "Big Buck Bunny not under Not in your library")
        XCTAssertFalse(library.exists, "nothing in the library matches Big Buck Bunny")
        settle()
        snapshot("search-elsewhere")
        select(bunny, in: app)

        // Its title page: Play from the addon, Sources, Request.
        let play = app.buttons["title.play"]
        XCTAssert(play.appears(within: 20), "no Play: the fake addon's streams did not arrive")
        XCTAssertEqual(app.staticTexts["title.name"].label, "Big Buck Bunny")
        XCTAssert(waitUntil(play.hasFocus), "Play should take focus once streams arrive")
        settle()
        snapshot("title-movie")
        remote.press(.select)
        expectPlayer(playing: "Big Buck Bunny", in: app)
        snapshot("addon-player")
        leavePlayer(returningTo: play, in: app)
        XCTAssert(waitUntil(play.label.hasPrefix("Resume")), "Play should offer to resume, got \(play.label)")

        select(app.buttons["title.sources"], in: app)
        let sources = app.descendants(matching: .any)["sources.list"]
        XCTAssert(sources.appears(within: 5), "Sources did not open")
        XCTAssertEqual(sources.buttons.count, 3, "expected the fake addon's three streams")
        XCTAssert(sources.buttons.element(boundBy: 0).label.contains("1080p"), "first source: \(sources.buttons.element(boundBy: 0).label)")
        XCTAssert(sources.buttons.element(boundBy: 1).label.contains("2160p"), "second source: \(sources.buttons.element(boundBy: 1).label)")
        XCTAssert(sources.buttons.element(boundBy: 0).label.contains("Zen Test Addon"))
        settle()
        snapshot("sources")
        // Picking a source plays it; closing the player comes back to the list.
        let third = sources.buttons.element(boundBy: 2)
        select(third, in: app)
        expectPlayer(playing: "Big Buck Bunny", in: app)
        leavePlayer(returningTo: third, in: app)
        remote.press(.menu)
        let sourcesButton = app.buttons["title.sources"]
        XCTAssert(waitUntil(sourcesButton.exists && sourcesButton.hasFocus), "Menu should go back from Sources to the title page")

        // Request, taking Seerr's defaults (the sheet's own test walks it); the badge takes the
        // Request button's place.
        let badge = app.descendants(matching: .any)["title.badge"]
        XCTAssertFalse(badge.exists, "Big Buck Bunny should start unrequested")
        select(app.buttons["title.request"], in: app)
        acceptRequestDefaults()
        XCTAssert(badge.appears(within: 15), "no status badge after requesting")
        XCTAssert(["Requested", "Processing"].contains(badge.label), "badge reads \(badge.label)")
        XCTAssertFalse(app.buttons["title.request"].exists, "Request should go once requested")
        settle()
        snapshot("title-requested")
    }

    /// The brief's rule: a title on the server shows only the server copy. The test movie
    /// "Plain MP4" takes the TMDB id of today's first Popular Movie for the length of the test.
    func testATitleOnTheServerOpensTheServerCopy() async throws {
        let popular = try await seerr.firstPopularMovie()
        let (server, seerr) = (server!, seerr!)
        try await server.setTMDBID(popular.id, ofMovie: "Plain MP4")
        addTeardownBlock {
            try await server.setTMDBID(nil, ofMovie: "Plain MP4")
            // Seerr's own scan may have seen the id; forget what it learned.
            try await seerr.clearRequests(movie: popular.id)
        }
        signInEverywhere()

        openTab("Discover", showing: app.otherElements["discover.Popular Movies"], in: app)
        let poster = app.otherElements["discover.Popular Movies"].buttons[popular.title].firstMatch
        XCTAssert(poster.appears(within: 20), "\(popular.title) is not in Popular Movies")
        XCTAssertEqual(poster.value as? String, "In Library", "the cache's TMDB id should mark \(popular.title) as on the server")
        focus(poster, in: app)
        settle()
        snapshot("discover-in-library")
        remote.press(.select)
        let title = app.descendants(matching: .any)["details.title"]
        XCTAssert(waitUntil(title.exists && title.label == "Plain MP4"), "the server's details page should open, not the TMDB title page")
        XCTAssertFalse(app.buttons["title.play"].exists, "no addon Play for a title the server has")
        settle()
        snapshot("in-library-details")
    }

    func testShowEpisodeFromAddon() throws {
        signInEverywhere()
        let field = openSearch()
        search("Breaking Bad", in: field)
        select(app.otherElements["search.elsewhere"].buttons["Breaking Bad"].firstMatch, in: app)

        let play = app.buttons["title.play"]
        XCTAssert(play.appears(within: 20), "no Play for the first episode")
        XCTAssert(play.label.contains("S1 E1"), "Play should start at S1 E1, got \(play.label)")
        let episodes = app.otherElements["title.episodes"]
        XCTAssert(episodes.buttons["Pilot"].appears(within: 15), "the season 1 episodes did not load")
        focus(episodes.buttons["Cat's in the Bag..."], in: app)
        settle()
        snapshot("title-show")

        // Below the episodes: Cast & Crew, creator first, then TMDB's facts.
        XCTAssert(app.descendants(matching: .any)["title.score.Critics"].exists, "no Rotten Tomatoes score for Breaking Bad")
        let cast = app.otherElements["title.cast"]
        XCTAssert(cast.exists, "no Cast & Crew row")
        XCTAssertEqual(cast.buttons.firstMatch.label, "Vince Gilligan, Creator")
        focus(cast.buttons["Bryan Cranston, Walter White"], in: app)
        settle()
        snapshot("title-show-cast")
        let about = app.buttons["title.about"]
        focus(about, in: app)
        for fact in ["AMC", "Created By", "Vince Gilligan", "62 in 5 seasons", "Ended"] {
            XCTAssert(about.label.localizedCaseInsensitiveContains(fact), "About lacks \(fact): \(about.label)")
        }
        settle()
        snapshot("title-show-about")

        // Selecting an episode plays it as tt0903747:1:2.
        focus(episodes.buttons["Cat's in the Bag..."], in: app)
        remote.press(.select)
        expectPlayer(playing: "S1 E2", in: app)
        snapshot("addon-episode-player")
        for _ in 0..<4 where app.descendants(matching: .any)["player.transport"].exists {
            remote.press(.menu)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        XCTAssert(waitUntil(play.label.contains("S1 E2")), "Play should follow the episode just played, got \(play.label)")
    }

    /// A movie's title page in full: scores and facts up top, then Cast & Crew and what TMDB
    /// knows, money included.
    func testMovieTitlePageShowsRatingsCastAndFacts() throws {
        signInEverywhere()
        let field = openSearch()
        search("Fight Club", in: field)
        select(app.otherElements["search.elsewhere"].buttons["Fight Club"].firstMatch, in: app)
        XCTAssert(app.staticTexts["title.name"].appears(within: 15), "the title page did not open")
        XCTAssert(app.descendants(matching: .any)["title.score.IMDb"].appears(within: 15), "no IMDb score for Fight Club")
        XCTAssert(app.descendants(matching: .any)["title.facts"].label.contains("2 h 19 min"), "facts read \(app.descendants(matching: .any)["title.facts"].label)")
        XCTAssert(waitUntil(!self.app.staticTexts["Finding streams…"].exists), "the addon lookup never finished")
        settle()
        snapshot("title-movie-hero")

        let cast = app.otherElements["title.cast"]
        XCTAssertEqual(cast.buttons.firstMatch.label, "David Fincher, Director")
        focus(cast.buttons["Edward Norton, Narrator"], in: app)
        settle()
        snapshot("title-movie-cast")
        let about = app.buttons["title.about"]
        focus(about, in: app)
        for fact in ["Directed By", "David Fincher", "Budget", "$63M", "Fox 2000 Pictures", "Mischief. Mayhem. Soap."] {
            XCTAssert(about.label.localizedCaseInsensitiveContains(fact), "About lacks \(fact): \(about.label)")
        }
        settle()
        snapshot("title-movie-about")
    }

    /// The request sheet for a user Seerr lets choose: every season to start with, then
    /// Sonarr's quality profiles and folders, each starting at Seerr's default, then a summary.
    /// The worker's Seerr user gets Advanced Requests for the test and loses it after.
    func testRequestSheetAsksSeasonsQualityAndFolder() async throws {
        try await SeerrTestServer.requireFakeArr()
        let (seerr, user) = (seerr!, server.user)
        try await seerr.clearRequests(tv: Self.saul)
        addTeardownBlock {
            try await seerr.clearRequests(tv: Self.saul)
            try await seerr.setPermissions(of: user, to: SeerrTestServer.requestOnly)
        }
        signInEverywhere()
        // Quick Connect made the Seerr user; Seerr reads permissions on each call.
        try await seerr.setPermissions(of: user, to: SeerrTestServer.requestOnly | SeerrTestServer.requestAdvanced)

        let field = openSearch()
        search("Better Call Saul", in: field)
        select(app.otherElements["search.elsewhere"].buttons["Better Call Saul"].firstMatch, in: app)
        let request = app.buttons["title.request"]
        XCTAssert(request.appears(within: 20), "no Request for Better Call Saul")
        select(request, in: app)

        // 1. Seasons: All chosen, Next focused.
        let sheet = app.descendants(matching: .any)["request.sheet"]
        let step = app.staticTexts["request.step"]
        XCTAssert(sheet.appears(within: 15), "the request sheet did not open")
        XCTAssertEqual(step.label, "Which Seasons?")
        XCTAssertEqual(app.buttons["request.all"].value as? String, "chosen", "All Seasons should start chosen")
        XCTAssertEqual(app.buttons["request.season.2"].value as? String, "chosen", "All covers season 2")
        XCTAssert(waitUntil(self.app.buttons["request.next"].hasFocus), "Next should take focus")
        settle()
        snapshot("request-seasons")
        // Picking a season narrows All to it; All again takes every season back.
        select(app.buttons["request.season.2"], in: app)
        XCTAssert(waitUntil(self.app.buttons["request.all"].value as? String == ""), "picking season 2 should narrow All")
        XCTAssertEqual(app.buttons["request.season.1"].value as? String, "")
        select(app.buttons["request.all"], in: app)
        XCTAssert(waitUntil(self.app.buttons["request.season.1"].value as? String == "chosen"), "All should choose every season again")
        select(app.buttons["request.next"], in: app)

        // 2. Quality: Seerr's default chosen and focused. Menu goes back a step, not out.
        XCTAssert(waitUntil(step.label == "Which Quality?"), "no quality step, got \(step.label)")
        let standard = app.buttons["request.profile.6"]
        XCTAssertEqual(standard.value as? String, "chosen", "Seerr's default profile should start chosen")
        XCTAssert(waitUntil(standard.hasFocus), "the default profile should take focus")
        settle()
        snapshot("request-quality")
        remote.press(.menu)
        XCTAssert(waitUntil(step.label == "Which Seasons?"), "Menu should step back to the seasons")
        select(app.buttons["request.next"], in: app)
        XCTAssert(waitUntil(step.label == "Which Quality?"))
        select(app.buttons["request.profile.4"], in: app)

        // 3. Folder: Seerr's default focused; choosing it moves on.
        XCTAssert(waitUntil(step.label == "Where To?"), "no folder step, got \(step.label)")
        let folder = app.buttons["request.folder./data/tv"]
        XCTAssert(waitUntil(folder.hasFocus), "the default folder should take focus")
        settle()
        snapshot("request-location")
        remote.press(.select)

        // 4. The summary, then Request.
        XCTAssert(waitUntil(step.label == "Request Better Call Saul?"), "no summary, got \(step.label)")
        XCTAssertEqual(app.staticTexts["request.summary.Seasons"].label, "All seasons")
        XCTAssertEqual(app.staticTexts["request.summary.Quality"].label, "HD-1080p")
        XCTAssertEqual(app.staticTexts["request.summary.Location"].label, "/data/tv")
        XCTAssert(waitUntil(self.app.buttons["request.send"].hasFocus), "Request should take focus")
        settle()
        snapshot("request-confirm")
        remote.press(.select)

        let badge = app.descendants(matching: .any)["title.badge"]
        XCTAssert(badge.appears(within: 15), "no status badge after requesting")
        XCTAssertFalse(sheet.exists, "the sheet should close")
        let sent = try await seerr.request(tv: Self.saul)
        XCTAssertEqual(sent["profileId"] as? Int, 4)
        XCTAssertEqual(sent["rootFolder"] as? String, "/data/tv")
        XCTAssertEqual((sent["seasons"] as? [Any])?.count, 6, "All should request every season")
        settle()
        snapshot("request-sent")
    }

    // MARK: Steps

    /// Jellyfin signed in at launch, Seerr through Quick Connect approved by the app, then the fake addon.
    private func signInEverywhere() {
        launchSignedIn(app, to: server)
        homeRow("Recently Added", in: app)

        openTab("Settings", showing: app.textFields["seerr.address"], in: app)
        XCTAssertEqual(app.textFields["seerr.address"].value as? String, seerr.url, "the address should start as Jellyfin's host on Seerr's port")
        select(app.buttons["seerr.signIn"], in: app)
        XCTAssert(app.staticTexts["seerr.status"].appears(within: 30), "Seerr Quick Connect never signed in: \(app.staticTexts["seerr.error"].exists ? app.staticTexts["seerr.error"].label : "")")
        XCTAssert(app.tabBars.buttons["Discover"].appears(within: 5), "no Discover tab after the Seerr sign-in")
        // Sign Out replacing Sign In and the new tab move focus; start again from the tab bar.
        openTab("Settings", showing: app.textFields["addons.link"], in: app)

        type(SeerrTestServer.addonURL, into: app.textFields["addons.link"], in: app)
        select(app.buttons["addons.install"], in: app)
        let row = app.descendants(matching: .any)["addon.row"]
        XCTAssert(row.appears(within: 15), "the addon did not install: \(app.staticTexts["addons.error"].exists ? app.staticTexts["addons.error"].label : "")")
        XCTAssert(row.label.contains("Zen Test Addon"), "addon row reads \(row.label)")
        settle()
        snapshot("settings")
        // Menu takes focus from a tab's content back up to the tab bar.
        let settingsTab = app.tabBars.buttons["Settings"]
        for _ in 0..<3 where !settingsTab.hasFocus {
            remote.press(.menu)
            _ = waitUntil(settingsTab.hasFocus, timeout: 2)
        }
        XCTAssert(settingsTab.hasFocus, "Menu did not return to the tab bar")
    }

    /// Select on each step of the request sheet, if it opens: focus starts on Seerr's default
    /// answer, and on Request at the end. A user with nothing to choose gets no sheet.
    private func acceptRequestDefaults() {
        let sheet = app.descendants(matching: .any)["request.sheet"]
        guard sheet.appears(within: 5) else { return }
        let send = app.buttons["request.send"]
        for _ in 0..<5 where !send.exists {
            let step = app.staticTexts["request.step"].label
            remote.press(.select)
            _ = waitUntil(self.app.staticTexts["request.step"].label != step, timeout: 3)
        }
        XCTAssert(waitUntil(send.hasFocus), "Request should take focus on the last step")
        remote.press(.select)
        XCTAssert(waitUntil(!sheet.exists), "the request sheet should close")
    }

    /// tvOS shows the search field and its keyboard once focus moves down into the tab.
    private func openSearch() -> XCUIElement {
        focus(app.tabBars.buttons["Search"], in: app)
        // The tab's content swaps in once focus rests on its name; pressing down earlier lands in the old tab.
        XCTAssert(app.descendants(matching: .any)["search.results"].appears(within: 5), "the Search tab did not open")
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

    /// The fake Radarr and Sonarr that seerr-up.sh adds to Seerr, from fake-arr.py, which scripts/ui-test.sh starts.
    static func requireFakeArr() async throws {
        guard (try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:7020/sonarr/api/v3/system/status")!)) != nil else {
            throw XCTSkip("no fake Sonarr; run scripts/test-server/fake-arr.py")
        }
    }

    /// Seerr's `Permission` bits: plain requests, and choosing a request's server, profile and folder.
    static let requestOnly = 32
    static let requestAdvanced = 8192

    /// Removes what Seerr knows of a movie (requests, scan results) as its admin, so Request starts from scratch.
    func clearRequests(movie tmdbID: Int) async throws {
        try await clearRequests("movie", tmdbID)
    }

    func clearRequests(tv tmdbID: Int) async throws {
        try await clearRequests("tv", tmdbID)
    }

    private func clearRequests(_ type: String, _ tmdbID: Int) async throws {
        let session = try await signedIn()
        guard let id = try await mediaInfo(type, tmdbID, session)?["id"] as? Int else { return }
        var delete = URLRequest(url: URL(string: url + "/api/v1/media/\(id)")!)
        delete.httpMethod = "DELETE"
        _ = try await session.data(for: delete)
    }

    /// The show's one request, as Seerr recorded it.
    func request(tv tmdbID: Int) async throws -> [String: Any] {
        let media = try await mediaInfo("tv", tmdbID, signedIn())
        return try XCTUnwrap((media?["requests"] as? [[String: Any]])?.first, "no request for show \(tmdbID)")
    }

    private func mediaInfo(_ type: String, _ tmdbID: Int, _ session: URLSession) async throws -> [String: Any]? {
        let (data, _) = try await session.data(from: URL(string: url + "/api/v1/\(type)/\(tmdbID)")!)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["mediaInfo"] as? [String: Any]
    }

    /// Sets the Seerr permissions of the user Jellyfin's `name` signed in as.
    func setPermissions(of name: String, to permissions: Int) async throws {
        let session = try await signedIn()
        let (data, _) = try await session.data(from: URL(string: url + "/api/v1/user?take=100")!)
        let users = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["results"] as? [[String: Any]] ?? []
        let user = try XCTUnwrap(users.first { $0["jellyfinUsername"] as? String == name }, "Seerr has no user \(name)")
        // Seerr's admin keeps every permission.
        guard let id = user["id"] as? Int, id != 1 else { return }
        var post = URLRequest(url: URL(string: url + "/api/v1/user/\(id)/settings/permissions")!)
        post.httpMethod = "POST"
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.httpBody = try JSONSerialization.data(withJSONObject: ["permissions": permissions])
        let (_, response) = try await session.data(for: post)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200, "setting \(name)'s Seerr permissions failed")
    }

    /// The first title of Discover's Popular Movies row today.
    func firstPopularMovie() async throws -> (id: Int, title: String) {
        let (data, _) = try await signedIn().data(from: URL(string: url + "/api/v1/discover/movies?page=1")!)
        let first = try XCTUnwrap(((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["results"] as? [[String: Any]])?.first)
        return (try XCTUnwrap(first["id"] as? Int), try XCTUnwrap(first["title"] as? String))
    }

    /// Signed in as Seerr's admin: zen, whom seerr-up.sh made admin, with the password every test user shares.
    func signedIn() async throws -> URLSession {
        let session = URLSession(configuration: .ephemeral)
        var signIn = URLRequest(url: URL(string: url + "/api/v1/auth/jellyfin")!)
        signIn.httpMethod = "POST"
        signIn.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let server = try XCTUnwrap(TestServer.main)
        signIn.httpBody = try JSONSerialization.data(withJSONObject: ["username": "zen", "password": server.password])
        _ = try await session.data(for: signIn)
        return session
    }
}

extension TestServer {
    /// Gives a test movie a TMDB provider id, or takes it away with nil, as Jellyfin's metadata editor does.
    func setTMDBID(_ tmdbID: Int?, ofMovie name: String) async throws {
        let (userID, token) = (try XCTUnwrap(userID), try XCTUnwrap(token))
        func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
            var request = URLRequest(url: URL(string: url + path)!)
            request.httpMethod = method
            request.setValue(
                "MediaBrowser Client=\"Zen UI tests\", Device=\"tests\", DeviceId=\"zen-ui-tests\", Version=\"1\", Token=\"\(token)\"",
                forHTTPHeaderField: "Authorization"
            )
            if let body {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssert((200..<300).contains((response as? HTTPURLResponse)?.statusCode ?? 0), "\(method) \(path) failed")
            return data.isEmpty ? [:] : try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        }
        let search = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? name
        let items = try await call("GET", "/Items?userId=\(userID)&recursive=true&includeItemTypes=Movie&searchTerm=\(search)")
        let id = try XCTUnwrap((items["Items"] as? [[String: Any]])?.first?["Id"] as? String, "no movie named \(name)")
        var item = try await call("GET", "/Items/\(id)?userId=\(userID)")
        var ids = item["ProviderIds"] as? [String: String] ?? [:]
        ids["Tmdb"] = tmdbID.map(String.init)
        item["ProviderIds"] = ids
        item["Trickplay"] = nil // Jellyfin cannot read its own trickplay entry back
        _ = try await call("POST", "/Items/\(id)", item)
    }
}
