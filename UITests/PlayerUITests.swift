import XCTest

/// The player screen against the local test server, driven with the Siri Remote through the
/// -ZenPlayItem debug entry. Run with scripts/player-ui-test.sh, which also keeps the app's log.
///
/// Each test puts back the watched state it changes on the shared test server.
@MainActor
final class PlayerUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: PlayerTestServer!
    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(PlayerTestServer.current, "run through scripts/player-ui-test.sh, which passes scripts/test-server/.env")
        app.launchEnvironment = server.launchEnvironment
    }

    func testTransportScrubPanelStatsAndSkipIntro() async throws {
        let movie = try await server.item(named: "Test Pattern")
        let server = server!
        addTeardownBlock { try await server.markUnplayed(movie.id) }
        app.launchArguments = ["-ZenPlayItem", "Test Pattern", "-ZenFakeSegments", "YES", "-ZenPlayStart", "0"]
        app.launch()

        // The fake intro runs from 5 to 20 s; select on its card skips to 20 s.
        let skip = element("player.card.skip")
        XCTAssert(skip.waitForExistence(timeout: 40), "Skip Intro never showed")
        shot("skip-intro")
        remote.press(.select)
        XCTAssert(waitUntil(!skip.exists, timeout: 5), "Skip Intro stayed after select")

        // Select shows the transport bar.
        remote.press(.select)
        XCTAssert(element("player.transport").waitForExistence(timeout: 5), "no transport bar")
        settle()
        shot("transport-bar")

        // Paused, right steps a scrub target ten seconds at a time with a trickplay thumbnail.
        remote.press(.playPause)
        for _ in 0..<3 { remote.press(.right) }
        let preview = element("player.preview")
        XCTAssert(preview.waitForExistence(timeout: 5), "no scrub preview")
        XCTAssert(waitUntil(preview.label == "Preview", timeout: 10), "the trickplay thumbnail never loaded")
        settle()
        shot("scrub-trickplay")
        remote.press(.select)

        // Down opens the info panel with the audio and subtitle lists.
        remote.press(.down)
        XCTAssert(element("player.panel").waitForExistence(timeout: 5), "no info panel")
        XCTAssert(element("player.audio.2").exists && element("player.subtitle.4").exists, "track lists incomplete")
        XCTAssert(waitUntil(self.element("player.audio.1").hasFocus, timeout: 3),
                  "the panel opened without focus on its first row; focused: \(focusedDescription)")
        settle()
        shot("info-panel")

        // The stats toggle, then Menu closes the panel and leaves the overlay up.
        focus(element("player.stats.toggle"))
        remote.press(.select)
        remote.press(.menu)
        XCTAssert(element("player.stats").waitForExistence(timeout: 5), "no stats overlay")
        hold(2.5)
        shot("stats-overlay")

        // Menu leaves the player; the stopped report moves the server's resume point.
        remote.press(.menu)
        XCTAssert(element("debug.ended").waitForExistence(timeout: 10), "the player did not close")
        let ended = element("debug.ended").label
        var position: TimeInterval = 0
        for _ in 0..<20 where position == 0 {
            position = try await server.userData(movie.id).position
            if position == 0 { try await Task.sleep(for: .milliseconds(500)) }
        }
        XCTAssertGreaterThan(position, 30, "resume point did not move (start was 0, scrubbed past 50 s)")
        record(resume: "Test Pattern resume point: \(movie.position) s before the session, \(position) s after (\(ended))")
    }

    func testUpNextCarriesTheSubtitleChoiceToTheNextEpisode() async throws {
        let second = try await server.item(named: "Second Light")
        let third = try await server.item(named: "Third Signal")
        let server = server!
        addTeardownBlock {
            try await server.markUnplayed(second.id)
            try await server.markUnplayed(third.id)
        }
        app.launchArguments = ["-ZenPlayItem", "Second Light", "-ZenFakeSegments", "YES", "-ZenPlayStart", "86"]
        app.launch()

        // Choose French subtitles on S1E2, once the file is open and its default subtitle shows.
        let frenchSubtitles = NSPredicate(format: "identifier BEGINSWITH 'player.subtitle.' AND label CONTAINS 'French'")
        let shownSubtitle = NSPredicate(format: "identifier BEGINSWITH 'player.subtitle.' AND identifier != 'player.subtitle.off' AND selected == true")
        hold(2)
        remote.press(.down)
        XCTAssert(element("player.panel").waitForExistence(timeout: 10), "no info panel")
        XCTAssert(app.buttons.matching(shownSubtitle).firstMatch.waitForExistence(timeout: 15), "no subtitle showed")
        let french = app.buttons.matching(frenchSubtitles).firstMatch
        XCTAssert(french.waitForExistence(timeout: 5), "no French subtitle row")
        focus(french)
        remote.press(.select)
        XCTAssert(waitUntil(french.isSelected, timeout: 5), "French did not become the shown subtitle")
        settle()
        shot("subtitle-chosen")
        remote.press(.menu)

        // The fake outro starts 20 s before the end: Next Episode counts down from there.
        let upNext = element("player.card.upNext")
        XCTAssert(upNext.waitForExistence(timeout: 40), "Next Episode never showed")
        hold(2)
        shot("up-next")

        // The countdown runs out and S1E3 starts with French subtitles, remembered for the show.
        XCTAssert(waitUntil(!upNext.exists, timeout: 20), "the countdown never finished")
        hold(3)
        remote.press(.down)
        let title = element("player.panel.title")
        XCTAssert(title.waitForExistence(timeout: 5), "no info panel on the next episode")
        XCTAssert(title.label.contains("Third Signal"), "expected S1E3, got \(title.label)")
        let frenchAgain = app.buttons.matching(frenchSubtitles).firstMatch
        XCTAssert(waitUntil(frenchAgain.isSelected, timeout: 10), "S1E3 did not start with French subtitles")
        settle()
        shot("remembered-subtitle")
        // Menu closes the panel, puts away Skip Intro if it shows, then leaves.
        for _ in 0..<3 where !element("debug.ended").exists {
            remote.press(.menu)
        }
        XCTAssert(element("debug.ended").waitForExistence(timeout: 10), "the player did not close")
    }

    /// Back closes one layer at a time: Skip Intro, a scrub, the track panel. Only with
    /// nothing left to close does it leave the player.
    func testBackClosesOneLayerAtATime() async throws {
        let movie = try await server.item(named: "Test Pattern")
        let server = server!
        addTeardownBlock { try await server.markUnplayed(movie.id) }
        app.launchArguments = ["-ZenPlayItem", "Test Pattern", "-ZenFakeSegments", "YES", "-ZenPlayStart", "0"]
        app.launch()
        let ended = element("debug.ended")

        let skip = element("player.card.skip")
        XCTAssert(skip.waitForExistence(timeout: 40), "Skip Intro never showed")
        remote.press(.menu)
        XCTAssert(waitUntil(!skip.exists, timeout: 5), "Back did not put away Skip Intro")
        expectStillPlaying(ended, "Back on Skip Intro left the player")

        remote.press(.playPause)
        remote.press(.right)
        XCTAssert(element("player.scrubTime").waitForExistence(timeout: 5), "no scrub")
        remote.press(.menu)
        XCTAssert(waitUntil(!self.element("player.scrubTime").exists, timeout: 5), "Back did not cancel the scrub")
        expectStillPlaying(ended, "Back on a scrub left the player")

        remote.press(.down)
        XCTAssert(element("player.panel").waitForExistence(timeout: 5), "no info panel")
        remote.press(.menu)
        XCTAssert(waitUntil(!self.element("player.panel").exists, timeout: 5), "Back did not close the panel")
        expectStillPlaying(ended, "Back on the panel left the player")

        for _ in 0..<3 where !ended.exists { remote.press(.menu) }
        XCTAssert(ended.waitForExistence(timeout: 10), "the player did not close")
    }

    /// Two seconds on, the player is still up and Select shows its transport bar.
    private func expectStillPlaying(_ ended: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        hold(2)
        XCTAssertFalse(ended.exists, message, file: file, line: line)
        if !element("player.transport").exists { remote.press(.select) }
        XCTAssert(element("player.transport").waitForExistence(timeout: 5), message, file: file, line: line)
    }

    // MARK: Helpers

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// Presses arrows toward `target` until it has focus.
    private func focus(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<12 {
            if target.hasFocus { return }
            guard let from = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true"))
                .allElementsBoundByIndex.last?.frame else { remote.press(.down); continue }
            let to = target.frame
            let button: XCUIRemote.Button =
                if to.minX >= from.maxX - 2 { .right }
                else if to.maxX <= from.minX + 2 { .left }
                else if to.midY > from.midY { .down }
                else { .up }
            remote.press(button)
        }
        XCTAssert(target.hasFocus, "could not move focus to \(target)", file: file, line: line)
    }

    private var focusedDescription: String {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).allElementsBoundByIndex
            .map { "\($0.elementType.rawValue):\($0.identifier):\($0.label)" }.joined(separator: ", ")
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Kept in the result bundle, and printed for scripts/player-ui-test.sh to file.
    private func record(resume text: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = "Resume position"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("resume-position: \(text)")
    }

    /// Lets animations finish before a screenshot.
    private func settle() {
        hold(1)
    }

    /// Keeps the run loop turning, which async test bodies cannot do themselves.
    private func hold(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}

/// The local Jellyfin from scripts/test-server, read from TEST_RUNNER_ variables.
private struct PlayerTestServer: Sendable {
    struct Item: Sendable {
        var id: String
        var position: TimeInterval
    }

    let url: String
    let userID: String
    let token: String
    let launchEnvironment: [String: String]

    static var current: PlayerTestServer? {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["JELLYFIN_URL"], let user = env["JELLYFIN_USER"], let password = env["JELLYFIN_PASSWORD"],
              let userID = env["JELLYFIN_USER_ID"], let token = env["JELLYFIN_TOKEN"] else { return nil }
        return PlayerTestServer(
            url: url, userID: userID, token: token,
            launchEnvironment: ["JELLYFIN_URL": url, "JELLYFIN_USER": user, "JELLYFIN_PASSWORD": password]
        )
    }

    func item(named name: String) async throws -> Item {
        let query = "recursive=true&includeItemTypes=Movie,Episode&enableUserData=true&searchTerm=\(name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? name)"
        let items = try await get("/Items?userId=\(userID)&\(query)")["Items"] as? [[String: Any]] ?? []
        guard let match = items.first(where: { $0["Name"] as? String == name }), let id = match["Id"] as? String else {
            throw URLError(.fileDoesNotExist, userInfo: [NSLocalizedDescriptionKey: "no item named \(name)"])
        }
        return Item(id: id, position: Self.position(match))
    }

    func userData(_ id: String) async throws -> Item {
        let items = try await get("/Items?userId=\(userID)&ids=\(id)&enableUserData=true")["Items"] as? [[String: Any]] ?? []
        return Item(id: id, position: items.first.map(Self.position) ?? 0)
    }

    /// Unplayed also clears the resume point.
    func markUnplayed(_ id: String) async throws {
        _ = try await send("DELETE", "/UserPlayedItems/\(id)?userId=\(userID)")
    }

    private static func position(_ item: [String: Any]) -> TimeInterval {
        let ticks = (item["UserData"] as? [String: Any])?["PlaybackPositionTicks"] as? Double ?? 0
        return ticks / 10_000_000
    }

    private func get(_ path: String) async throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: try await send("GET", path)) as? [String: Any] ?? [:]
    }

    private func send(_ method: String, _ path: String) async throws -> Data {
        var request = URLRequest(url: URL(string: url + path)!)
        request.httpMethod = method
        request.setValue(
            "MediaBrowser Client=\"Zen UI tests\", Device=\"tests\", DeviceId=\"zen-player-ui-tests\", Version=\"1\", Token=\"\(token)\"",
            forHTTPHeaderField: "Authorization"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse, userInfo: ["status": status]) }
        return data
    }
}
