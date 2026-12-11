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

    func testRestScrubberTrickplayAndSkipIntro() async throws {
        let movie = try await server.item(named: "Test Pattern")
        let server = server!
        addTeardownBlock { try await server.markUnplayed(movie.id) }
        app.launchArguments = ["-ZenForgetChoices", "YES", "-ZenPlayItem", "Test Pattern", "-ZenFakeSegments", "YES", "-ZenPlayStart", "0"]
        app.launch()

        // The fake intro runs from 5 to 20 s; select on its card skips to 20 s.
        let skip = element("player.card.skip")
        XCTAssert(skip.appears(within: 40), "Skip Intro never showed")
        shot("skip-intro")
        remote.press(.select)
        XCTAssert(waitUntil(!skip.exists, timeout: 5), "Skip Intro stayed after select")

        // At rest nothing covers the video.
        let scrubber = element("player.transport")
        hold(2)
        XCTAssertFalse(scrubber.exists, "chrome showed at rest")
        shot("rest")

        // Select pauses and shows the scrubber: elapsed, remaining, when playback ends, the chapter.
        remote.press(.select)
        XCTAssert(scrubber.appears(within: 5), "select did not show the scrubber")
        XCTAssert(element("player.endsAt").label.hasPrefix("Ends at "), "no end time: \(element("player.endsAt").label)")
        XCTAssert(element("player.chapter").exists, "no chapter name beside the title")
        XCTAssert(element("player.panelHint").exists, "no hint of the options panel")
        let paused = element("player.elapsed").label
        hold(1.5)
        XCTAssertEqual(element("player.elapsed").label, paused, "select did not pause")
        settle()
        shot("scrubber")

        // Paused, right steps a scrub target ten seconds at a time with a trickplay thumbnail.
        for _ in 0..<3 { remote.press(.right) }
        let preview = element("player.preview")
        XCTAssert(preview.appears(within: 5), "no scrub preview")
        XCTAssert(waitUntil(preview.label == "Preview", timeout: 10), "the trickplay thumbnail never loaded")
        settle()
        shot("scrub-trickplay")
        remote.press(.select)
        expectTimeMoving()

        // Back hides the scrubber, then leaves; the stopped report moves the server's resume point.
        remote.press(.menu)
        XCTAssert(waitUntil(!scrubber.exists, timeout: 5), "Back did not hide the scrubber")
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

    /// Down opens the options panel on Info; focus along its tabs switches them, and each tab's
    /// rows act in place: a subtitle, the stats overlay, a chapter.
    func testOptionsPanelTabs() async throws {
        let movie = try await server.item(named: "Test Pattern")
        let server = server!
        addTeardownBlock { try await server.markUnplayed(movie.id) }
        app.launchArguments = ["-ZenForgetChoices", "YES", "-ZenPlayItem", "Test Pattern", "-ZenPlayStart", "35"]
        app.launch()
        hold(3)

        let panel = element("player.panel")
        remote.press(.down)
        XCTAssert(panel.appears(within: 5), "down did not open the panel")
        XCTAssert(waitUntil(self.element("player.tab.info").hasFocus, timeout: 3), "the panel opened without focus on Info; focused: \(focusedDescription)")
        XCTAssert(element("player.info.video").label.contains("H.264"), "Info does not name the video format: \(element("player.info.video").label)")
        settle()
        shot("panel-info")

        // Subtitles: down lands on the shown track; choosing another keeps the panel open.
        remote.press(.right)
        XCTAssert(waitUntil(self.element("player.tab.subtitles").isSelected, timeout: 3), "focus on Subtitles did not open it")
        remote.press(.down)
        let shown = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.subtitle.' AND selected == true")).firstMatch
        XCTAssert(waitUntil(shown.hasFocus, timeout: 3), "down did not land on the shown subtitle; focused: \(focusedDescription)")
        let off = element("player.subtitle.off")
        focus(off)
        remote.press(.select)
        XCTAssert(waitUntil(off.isSelected, timeout: 5), "Off did not become the shown subtitle")
        XCTAssert(panel.exists, "choosing a subtitle closed the panel")
        settle()
        shot("panel-subtitles")

        // Audio: the playing track is checked.
        openTab("audio")
        remote.press(.down)
        XCTAssert(waitUntil(self.element("player.audio.1").hasFocus, timeout: 3), "down did not land on the playing audio; focused: \(focusedDescription)")
        settle()
        shot("panel-audio")

        // Video: Playback Stats on shows the stats overlay behind the panel.
        openTab("video")
        let statsOn = element("player.stats.on")
        focus(statsOn)
        remote.press(.select)
        XCTAssert(element("player.stats").appears(within: 5), "Playback Stats did not show the overlay")
        settle()
        shot("panel-video")

        // Chapters: cards with the playing one marked; choosing one seeks there and shows the scrubber.
        openTab("chapters")
        remote.press(.down)
        let focusedCard = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.chapter.' AND hasFocus == true")).firstMatch
        XCTAssert(waitUntil(focusedCard.exists && focusedCard.isSelected, timeout: 3), "down did not land on the chapter playing; focused: \(focusedDescription)")
        remote.press(.right)
        remote.press(.right)
        XCTAssert(waitUntil(focusedCard.exists && !focusedCard.isSelected, timeout: 3), "right did not move along the chapters; focused: \(focusedDescription)")
        settle()
        shot("panel-chapters")
        // A card reads "Chapter 4, 1:30".
        let start = seconds(String(focusedCard.label.split(separator: ",").last ?? "").trimmingCharacters(in: .whitespaces))
        remote.press(.select)
        XCTAssert(waitUntil(!panel.exists, timeout: 5), "choosing a chapter left the panel open")
        let elapsed = element("player.elapsed")
        XCTAssert(elapsed.appears(within: 5), "choosing a chapter did not show the scrubber")
        XCTAssert(waitUntil((start...start + 5).contains(self.seconds(elapsed.label)), timeout: 5), "the chapter starts at \(start) s, elapsed \(elapsed.label)")

        // With the panel closed, the stats overlay stays over the playing video.
        remote.press(.menu)
        hold(2)
        XCTAssert(element("player.stats").exists, "the stats overlay went with the panel")
        shot("stats-hud")

        // Up past the tabs closes the panel.
        remote.press(.down)
        XCTAssert(panel.appears(within: 5), "down did not reopen the panel")
        XCTAssert(waitUntil(self.element("player.tab.chapters").hasFocus, timeout: 3), "the panel did not reopen on Chapters; focused: \(focusedDescription)")
        remote.press(.up)
        XCTAssert(waitUntil(!panel.exists, timeout: 5), "up past the tabs did not close the panel")
        leavePlayer()
    }

    func testUpNextCarriesTheSubtitleChoiceToTheNextEpisode() async throws {
        let second = try await server.item(named: "Second Light")
        let third = try await server.item(named: "Third Signal")
        let server = server!
        addTeardownBlock {
            try await server.markUnplayed(second.id)
            try await server.markUnplayed(third.id)
        }
        app.launchArguments = ["-ZenForgetChoices", "YES", "-ZenPlayItem", "Second Light", "-ZenFakeSegments", "YES", "-ZenPlayStart", "86"]
        app.launch()

        // Choose French subtitles on S1E2 from the panel, once its default subtitle shows.
        let french = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.subtitle.' AND label CONTAINS 'French'")).firstMatch
        let shownSubtitle = NSPredicate(format: "identifier BEGINSWITH 'player.subtitle.' AND identifier != 'player.subtitle.off' AND selected == true")
        let panel = element("player.panel")
        hold(2)
        remote.press(.down)
        XCTAssert(panel.appears(within: 5), "down did not open the panel")
        openTab("subtitles")
        let shown = app.buttons.matching(shownSubtitle).firstMatch
        XCTAssert(shown.appears(within: 15), "no subtitle showed")
        focus(french)
        remote.press(.select)
        XCTAssert(waitUntil(french.isSelected, timeout: 5), "French did not become the shown subtitle")
        settle()
        shot("subtitle-chosen")
        remote.press(.menu)
        XCTAssert(waitUntil(!panel.exists, timeout: 5), "Back did not close the panel")

        // The fake outro starts 20 s before the end: Next Episode counts down from there.
        let upNext = element("player.card.upNext")
        XCTAssert(upNext.appears(within: 40), "Next Episode never showed")
        hold(2)
        shot("up-next")

        // The countdown runs out and S1E3 starts with French subtitles, remembered for the show.
        XCTAssert(waitUntil(!upNext.exists, timeout: 20), "the countdown never finished")
        hold(3)
        remote.press(.down)
        XCTAssert(panel.appears(within: 5), "no panel on the next episode")
        XCTAssert(element("player.info.title").label.contains("Third Signal"), "expected S1E3, got \(element("player.info.title").label)")
        openTab("subtitles")
        XCTAssert(waitUntil(french.isSelected, timeout: 10), "S1E3 did not start with French subtitles")
        settle()
        shot("remembered-subtitle")
        leavePlayer()
    }

    /// Back closes one layer at a time: Skip Intro, a scrub, the panel, the scrubber. Only with
    /// nothing left to close does it leave the player.
    func testBackClosesOneLayerAtATime() async throws {
        let movie = try await server.item(named: "Test Pattern")
        let server = server!
        addTeardownBlock { try await server.markUnplayed(movie.id) }
        app.launchArguments = ["-ZenForgetChoices", "YES", "-ZenPlayItem", "Test Pattern", "-ZenFakeSegments", "YES", "-ZenPlayStart", "0"]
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

        // Back on the panel closes it, with the video playing.
        remote.press(.down)
        let panel = element("player.panel")
        XCTAssert(panel.appears(within: 5), "down did not open the panel")
        openTab("audio")
        remote.press(.down)
        XCTAssert(waitUntil(self.element("player.audio.1").hasFocus, timeout: 3), "down did not land on the playing track; focused: \(focusedDescription)")
        remote.press(.menu)
        XCTAssert(waitUntil(!panel.exists, timeout: 5), "Back did not close the panel")
        hold(2)
        XCTAssertFalse(ended.exists, "Back on the panel left the player")

        // Back with the scrubber up hides it and the video plays on.
        XCTAssertNotNil(playingPosition(), "no scrubber over the playing video")
        remote.press(.menu)
        XCTAssert(waitUntil(!self.element("player.transport").exists, timeout: 5), "Back did not hide the scrubber")
        hold(2)
        XCTAssertFalse(ended.exists, "Back on the scrubber left the player")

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
        app.launchArguments = ["-ZenForgetChoices", "YES", "-ZenPlayItem", "Test Pattern", "-ZenShowStats", "YES", "-ZenPlayStart", "150"]
        app.launch()

        let stats = element("player.stats")
        XCTAssert(stats.appears(within: 40), "no stats overlay")
        let elapsed = element("player.elapsed")
        var playing: Int?
        XCTAssert(waitUntil({ playing = self.playingPosition(); return (playing ?? 0) >= 151 }(), timeout: 30),
                  "never played on from 2:30; last at \(playing.map(String.init) ?? "-") s")
        let seeksBefore = seekCount(stats)
        let from = playing ?? 0

        remote.press(.left, forDuration: 3)
        XCTAssert(elapsed.exists, "no scrubber after the hold")
        let to = seconds(elapsed.label)
        XCTAssertGreaterThan(from - to, 60, "a 3 s hold moved from \(from) s only to \(to) s")
        shot("hold-seek-released")
        expectTimeMoving()
        // The overlay refreshes once a second.
        hold(1)
        XCTAssertEqual(seekCount(stats), seeksBefore + 1, "letting go should seek exactly once")
        leavePlayer()
    }

    /// Moves focus up to the panel's tabs and along to `tab` one press at a time, and waits for it to open.
    private func openTab(_ tab: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = element("player.tab.\(tab)")
        let focusedTab = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.tab.' AND hasFocus == true")).firstMatch
        let focusedRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'player.' AND NOT identifier BEGINSWITH 'player.tab.' AND hasFocus == true")).firstMatch
        XCTAssert(waitUntil(focusedTab.exists || focusedRow.exists, timeout: 5), "nothing in the panel has focus; focused: \(focusedDescription)", file: file, line: line)
        // One press at a time: an up press that reaches the tabs too early would close the panel.
        for _ in 0..<15 where !focusedTab.exists {
            remote.press(.up)
            _ = waitUntil(focusedTab.exists, timeout: 2)
        }
        let order = ["info", "subtitles", "audio", "video", "chapters"]
        for _ in 0..<order.count {
            guard focusedTab.exists, let from = order.firstIndex(of: String(focusedTab.identifier.dropFirst("player.tab.".count))),
                  let to = order.firstIndex(of: tab), from != to else { break }
            let before = focusedTab.identifier
            remote.press(to > from ? .right : .left)
            _ = waitUntil(focusedTab.exists && focusedTab.identifier != before, timeout: 2)
        }
        XCTAssert(waitUntil(button.hasFocus && button.isSelected, timeout: 3), "focus on \(tab) did not open it; focused: \(focusedDescription)", file: file, line: line)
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
    /// the rows keep one left edge, width and height, and the column scrolls past four.
    func testLongTrackColumnsLineUp() async throws {
        let movie = try await server.item(named: "Test Pattern")
        let server = server!
        addTeardownBlock { try await server.markUnplayed(movie.id) }
        app.launchArguments = ["-ZenForgetChoices", "YES", "-ZenPlayItem", "Test Pattern", "-ZenFakeTracks", "YES", "-ZenPlayStart", "30"]
        app.launch()

        hold(2)
        remote.press(.down)
        let panel = element("player.panel")
        XCTAssert(panel.appears(within: 5), "down did not open the panel")
        openTab("subtitles")
        remote.press(.down)
        settle()
        shot("subtitles-menu-long")
        expectRowsLineUp(in: panel, prefix: "player.subtitle.", count: 12)
        focus(element("player.subtitle.208"))
        settle()
        shot("subtitles-menu-long-end")
        expectRowsLineUp(in: panel, prefix: "player.subtitle.", count: 12)

        openTab("audio")
        settle()
        shot("audio-menu-long")
        expectRowsLineUp(in: panel, prefix: "player.audio.", count: 4)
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
        XCTAssertGreaterThanOrEqual(visible.count, min(count, 4), "rows on screen", file: file, line: line)
        let edges = Set(visible.filter { !$0.hasFocus }.map { $0.frame.minX.rounded() })
        XCTAssertEqual(edges.count, 1, "row content starts at different edges: \(edges.sorted())", file: file, line: line)
        let centres = visible.map { $0.frame.midY }.sorted()
        let pitches = Set(zip(centres, centres.dropFirst()).map { ($1 - $0).rounded() })
        XCTAssertEqual(pitches.count, 1, "rows are unevenly spaced: \(pitches.sorted())", file: file, line: line)
    }

    /// Two seconds on, the player is still up, playing, with its scrubber showing.
    private func expectStillPlaying(_ ended: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        hold(2)
        XCTAssertFalse(ended.exists, message, file: file, line: line)
        XCTAssertNotNil(playingPosition(), message, file: file, line: line)
    }

    /// Shows the scrubber over playing video: select shows it and toggles pause, so play-pause
    /// once more if the time stands still. The elapsed seconds once they move under it, or nil.
    private func playingPosition() -> Int? {
        let transport = element("player.transport")
        let elapsed = element("player.elapsed")
        let shown = { elapsed.exists ? elapsed.label : "" }
        for _ in 0..<4 {
            if !transport.exists {
                remote.press(.select)
                _ = transport.waitForExistence(timeout: 2)
            }
            let before = shown()
            hold(1.5)
            let now = shown()
            if !now.isEmpty, now != before { return seconds(now) }
            remote.press(.playPause)
            hold(0.5)
        }
        return nil
    }

    /// The elapsed time on the bar moves on.
    private func expectTimeMoving(file: StaticString = #filePath, line: UInt = #line) {
        let elapsed = element("player.elapsed")
        let shown = { elapsed.exists ? elapsed.label : "" }
        let before = shown()
        XCTAssert(waitUntil(!shown().isEmpty && shown() != before, timeout: 4), "the video is not playing: elapsed stayed at \(before)", file: file, line: line)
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

    /// Presses arrows toward `target` until it has focus: up or down first, so a row below the
    /// tabs is reached by going down into its column, not sideways along the tabs.
    private func focus(_ target: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        focus(target, in: app, file: file, line: line)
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
