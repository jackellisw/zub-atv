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

    func testTransportScrubStatsAndSkipIntro() async throws {
        let movie = try await server.item(named: "Test Pattern")
        let server = server!
        addTeardownBlock { try await server.markUnplayed(movie.id) }
        app.launchArguments = ["-ZenPlayItem", "Test Pattern", "-ZenFakeSegments", "YES", "-ZenPlayStart", "0"]
        app.launch()

        // The fake intro runs from 5 to 20 s; select on its card skips to 20 s.
        let skip = element("player.card.skip")
        XCTAssert(skip.appears(within: 40), "Skip Intro never showed")
        shot("skip-intro")
        remote.press(.select)
        XCTAssert(waitUntil(!skip.exists, timeout: 5), "Skip Intro stayed after select")

        // Select shows the transport bar.
        remote.press(.select)
        XCTAssert(element("player.transport").appears(within: 5), "no transport bar")
        settle()
        shot("transport-bar")

        // Paused, right steps a scrub target ten seconds at a time with a trickplay thumbnail.
        remote.press(.playPause)
        for _ in 0..<3 { remote.press(.right) }
        let preview = element("player.preview")
        XCTAssert(preview.appears(within: 5), "no scrub preview")
        XCTAssert(waitUntil(preview.label == "Preview", timeout: 10), "the trickplay thumbnail never loaded")
        settle()
        shot("scrub-trickplay")
        remote.press(.select)

        // Down moves focus to the bar's buttons, Subtitles first.
        remote.press(.down)
        XCTAssert(waitUntil(self.element("player.button.subtitles").hasFocus, timeout: 3),
                  "down did not focus Subtitles; focused: \(focusedDescription)")
        settle()
        shot("bar-buttons")

        // Stats toggles the overlay and keeps focus.
        let stats = element("player.button.stats")
        focus(stats)
        remote.press(.select)
        XCTAssert(element("player.stats").appears(within: 5), "Stats did not show the overlay")
        XCTAssert(stats.hasFocus && stats.isSelected, "Stats should keep focus and show as on")
        hold(2.5)
        shot("stats")
        remote.press(.select)
        XCTAssert(waitUntil(!self.element("player.stats").exists, timeout: 5), "Stats did not hide the overlay")

        // Up gives focus back to the scrub bar; down returns to Subtitles.
        remote.press(.up)
        XCTAssert(waitUntil(!stats.hasFocus, timeout: 3), "up did not leave the buttons; focused: \(focusedDescription)")
        XCTAssert(element("player.transport").exists, "up hid the bar")
        remote.press(.down)
        XCTAssert(waitUntil(self.element("player.button.subtitles").hasFocus, timeout: 3),
                  "down did not focus Subtitles again; focused: \(focusedDescription)")

        // Back hides the bar, then leaves; the stopped report moves the server's resume point.
        remote.press(.menu)
        XCTAssert(waitUntil(!self.element("player.transport").exists, timeout: 5), "Back did not hide the bar")
        leavePlayer()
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

        // Choose French subtitles on S1E2 from the bar, once its default subtitle shows.
        let frenchSubtitles = NSPredicate(format: "identifier BEGINSWITH 'player.subtitle.' AND label CONTAINS 'French'")
        let shownSubtitle = NSPredicate(format: "identifier BEGINSWITH 'player.subtitle.' AND identifier != 'player.subtitle.off' AND selected == true")
        let subtitles = element("player.button.subtitles")
        let menu = element("player.menu.subtitles")
        hold(2)
        remote.press(.select)
        remote.press(.down)
        XCTAssert(waitUntil(subtitles.hasFocus, timeout: 5), "down did not focus Subtitles; focused: \(focusedDescription)")
        remote.press(.select)
        XCTAssert(menu.appears(within: 5), "Subtitles did not open its menu")
        let shown = app.buttons.matching(shownSubtitle).firstMatch
        XCTAssert(shown.appears(within: 15), "no subtitle showed")
        XCTAssert(waitUntil(shown.hasFocus, timeout: 3), "the menu opened without focus on the shown subtitle; focused: \(focusedDescription)")
        settle()
        shot("subtitles-menu")
        let french = app.buttons.matching(frenchSubtitles).firstMatch
        focus(french)
        remote.press(.select)
        XCTAssert(waitUntil(!menu.exists, timeout: 5), "choosing French did not close the menu")
        XCTAssert(waitUntil(subtitles.hasFocus, timeout: 3), "focus did not go back to Subtitles; focused: \(focusedDescription)")
        remote.press(.select)
        XCTAssert(waitUntil(french.isSelected, timeout: 5), "French did not become the shown subtitle")
        settle()
        shot("subtitle-chosen")
        remote.press(.menu)
        remote.press(.menu)

        // The fake outro starts 20 s before the end: Next Episode counts down from there.
        let upNext = element("player.card.upNext")
        XCTAssert(upNext.appears(within: 40), "Next Episode never showed")
        hold(2)
        shot("up-next")

        // The countdown runs out and S1E3 starts with French subtitles, remembered for the show.
        XCTAssert(waitUntil(!upNext.exists, timeout: 20), "the countdown never finished")
        hold(3)
        remote.press(.select)
        let title = element("player.title")
        XCTAssert(title.appears(within: 5), "no transport bar on the next episode")
        XCTAssert(title.label.contains("Third Signal"), "expected S1E3, got \(title.label)")
        remote.press(.down)
        XCTAssert(waitUntil(subtitles.hasFocus, timeout: 5), "down did not focus Subtitles; focused: \(focusedDescription)")
        remote.press(.select)
        XCTAssert(waitUntil(french.isSelected, timeout: 10), "S1E3 did not start with French subtitles")
        settle()
        shot("remembered-subtitle")
        leavePlayer()
    }

    /// Back closes one layer at a time: Skip Intro, a scrub, a track menu, the bar. Only with
    /// nothing left to close does it leave the player.
    func testBackClosesOneLayerAtATime() async throws {
        let movie = try await server.item(named: "Test Pattern")
        let server = server!
        addTeardownBlock { try await server.markUnplayed(movie.id) }
        app.launchArguments = ["-ZenPlayItem", "Test Pattern", "-ZenFakeSegments", "YES", "-ZenPlayStart", "0"]
        app.launch()
        let ended = element("debug.ended")

        let skip = element("player.card.skip")
        XCTAssert(skip.appears(within: 40), "Skip Intro never showed")
        remote.press(.menu)
        XCTAssert(waitUntil(!skip.exists, timeout: 5), "Back did not put away Skip Intro")
        expectStillPlaying(ended, "Back on Skip Intro left the player")

        remote.press(.playPause)
        remote.press(.right)
        XCTAssert(element("player.scrubTime").appears(within: 5), "no scrub")
        remote.press(.menu)
        XCTAssert(waitUntil(!self.element("player.scrubTime").exists, timeout: 5), "Back did not cancel the scrub")
        expectStillPlaying(ended, "Back on a scrub left the player")

        // Back on the Audio menu closes it and leaves the bar up, with the video playing.
        remote.press(.playPause)
        remote.press(.down)
        let audio = element("player.button.audio")
        focus(audio)
        remote.press(.select)
        let menu = element("player.menu.audio")
        XCTAssert(menu.appears(within: 5), "Audio did not open its menu")
        XCTAssert(waitUntil(self.element("player.audio.1").hasFocus, timeout: 3),
                  "the menu opened without focus on the playing track; focused: \(focusedDescription)")
        settle()
        shot("audio-menu")
        remote.press(.menu)
        XCTAssert(waitUntil(!menu.exists, timeout: 5), "Back did not close the Audio menu")
        XCTAssert(waitUntil(audio.hasFocus, timeout: 3), "focus did not go back to Audio; focused: \(focusedDescription)")
        expectStillPlaying(ended, "Back on the Audio menu left the player")
        expectTimeMoving()

        // Back with no menu open hides the bar and the video plays on.
        remote.press(.menu)
        XCTAssert(waitUntil(!self.element("player.transport").exists, timeout: 5), "Back did not hide the bar")
        hold(2)
        XCTAssertFalse(ended.exists, "Back on the bar left the player")

        // Nothing left to close: Back leaves.
        remote.press(.menu)
        XCTAssert(ended.appears(within: 10), "the player did not close")
    }

    /// Holding left scrubs back faster the longer it is held; letting go seeks once and plays on.
    /// Left, from near the end, because three seconds held carries a scrub past the whole file.
    func testHoldingLeftScrubsFastAndSeeksOnce() async throws {
        let movie = try await server.item(named: "Test Pattern")
        let server = server!
        addTeardownBlock { try await server.markUnplayed(movie.id) }
        app.launchArguments = ["-ZenPlayItem", "Test Pattern", "-ZenShowStats", "YES", "-ZenPlayStart", "150"]
        app.launch()

        let stats = element("player.stats")
        XCTAssert(stats.appears(within: 40), "no stats overlay")
        let elapsed = element("player.elapsed")
        XCTAssert(waitUntil(self.showBar() && self.seconds(elapsed.label) >= 151, timeout: 30),
                  "never played on from 2:30; elapsed \(elapsed.label)")
        let seeksBefore = seekCount(stats)
        let from = seconds(elapsed.label)

        remote.press(.left, forDuration: 3)
        XCTAssert(elapsed.exists, "no transport bar after the hold")
        let to = seconds(elapsed.label)
        XCTAssertGreaterThan(from - to, 60, "a 3 s hold moved from \(from) s only to \(to) s")
        // The overlay refreshes once a second.
        hold(2.5)
        XCTAssertEqual(seekCount(stats), seeksBefore + 1, "letting go should seek exactly once")
        settle()
        shot("hold-seek-released")
        expectTimeMoving()
        leavePlayer()
    }

    /// Shows the transport bar if it is hidden; true once it is up.
    private func showBar() -> Bool {
        if !element("player.transport").exists { remote.press(.select) }
        return element("player.transport").waitForExistence(timeout: 2)
    }

    /// `1:02:03` or `2:30` in seconds.
    private func seconds(_ clock: String) -> Int {
        clock.split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    /// The `seeks N` part of the stats overlay's Timing row, or 0 before the first seek.
    private func seekCount(_ stats: XCUIElement) -> Int {
        let row = stats.staticTexts.matching(NSPredicate(format: "label CONTAINS 'seeks '")).firstMatch
        guard row.exists, let match = row.label.firstMatch(of: /seeks (\d+)/) else { return 0 }
        return Int(match.1) ?? 0
    }

    /// Nine more subtitles and two more audio tracks than the file has, some with long titles:
    /// the rows keep one left edge, width and height, and the list scrolls past seven.
    func testLongTrackMenusLineUp() async throws {
        let movie = try await server.item(named: "Test Pattern")
        let server = server!
        addTeardownBlock { try await server.markUnplayed(movie.id) }
        app.launchArguments = ["-ZenPlayItem", "Test Pattern", "-ZenFakeTracks", "YES", "-ZenPlayStart", "30"]
        app.launch()

        hold(2)
        remote.press(.select)
        remote.press(.down)
        XCTAssert(waitUntil(self.element("player.button.subtitles").hasFocus, timeout: 5), "down did not focus Subtitles")
        remote.press(.select)
        let menu = element("player.menu.subtitles")
        XCTAssert(menu.appears(within: 5), "Subtitles did not open its menu")
        settle()
        shot("subtitles-menu-long")
        expectRowsLineUp(in: menu, prefix: "player.subtitle.", count: 12)
        focus(element("player.subtitle.208"))
        settle()
        shot("subtitles-menu-long-end")
        expectRowsLineUp(in: menu, prefix: "player.subtitle.", count: 12)
        remote.press(.menu)

        focus(element("player.button.audio"))
        remote.press(.select)
        let audioMenu = element("player.menu.audio")
        XCTAssert(audioMenu.appears(within: 5), "Audio did not open its menu")
        settle()
        shot("audio-menu-long")
        expectRowsLineUp(in: audioMenu, prefix: "player.audio.", count: 4)
        remote.press(.menu)
        remote.press(.menu)
        leavePlayer()
    }

    /// The rows inside `menu`'s frame are evenly spaced, and their content starts at one left
    /// edge. A focused row reports its highlight's frame and the others their content's, so
    /// the edge is read from rows without focus and the spacing from row centres.
    private func expectRowsLineUp(in menu: XCUIElement, prefix: String, count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).allElementsBoundByIndex
        XCTAssertEqual(rows.count, count, "rows in the menu", file: file, line: line)
        let visible = rows.filter { menu.frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        XCTAssertGreaterThanOrEqual(visible.count, min(count, 7), "rows on screen", file: file, line: line)
        let edges = Set(visible.filter { !$0.hasFocus }.map { $0.frame.minX.rounded() })
        XCTAssertEqual(edges.count, 1, "row content starts at different edges: \(edges.sorted())", file: file, line: line)
        let centres = visible.map { $0.frame.midY }.sorted()
        let pitches = Set(zip(centres, centres.dropFirst()).map { ($1 - $0).rounded() })
        XCTAssertEqual(pitches.count, 1, "rows are unevenly spaced: \(pitches.sorted())", file: file, line: line)
    }

    /// Two seconds on, the player is still up and Select shows its transport bar.
    private func expectStillPlaying(_ ended: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        hold(2)
        XCTAssertFalse(ended.exists, message, file: file, line: line)
        if !element("player.transport").exists { remote.press(.select) }
        XCTAssert(element("player.transport").appears(within: 5), message, file: file, line: line)
    }

    /// The elapsed time on the bar moves on.
    private func expectTimeMoving(file: StaticString = #filePath, line: UInt = #line) {
        let elapsed = element("player.elapsed")
        let before = elapsed.label
        XCTAssert(waitUntil(elapsed.label != before, timeout: 4), "the video is not playing: elapsed stayed at \(before)", file: file, line: line)
    }

    /// Back until the player has closed, one press at a time.
    private func leavePlayer(file: StaticString = #filePath, line: UInt = #line) {
        let ended = element("debug.ended")
        for _ in 0..<5 where !ended.exists {
            remote.press(.menu)
            _ = waitUntil(ended.exists, timeout: 2)
        }
        XCTAssert(ended.exists, "the player did not close", file: file, line: line)
    }

    // MARK: Helpers

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier]
    }

    /// Presses arrows toward `target` until it has focus.
    private func focus(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<20 {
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
