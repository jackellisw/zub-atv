import XCTest

/// Sign-in, playback and sign-out against the local Emby test server (scripts/test-server/emby-up.sh).
@MainActor
final class EmbyUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.emby, "run through scripts/ui-test.sh with scripts/test-server/.env.emby present")
        app.launchArguments = ["-reset"]
    }

    func testPasswordSignInPlayThenSignOut() async throws {
        app.launch()
        let address = app.textFields["setup.address"]
        XCTAssert(address.appears(within: 10), "setup did not show")
        type(server.url.replacingOccurrences(of: "http://", with: ""), into: address, in: app)
        settle()
        snapshot("emby-setup")
        select(app.buttons["setup.connect"], in: app)

        // Emby has no Quick Connect, so the address leads straight to the password form.
        let username = app.textFields["signIn.username"]
        XCTAssert(username.appears(within: 15), "Emby should go straight to the password form")
        XCTAssertFalse(app.staticTexts["quickConnect.code"].exists)
        type(server.user, into: username, in: app)
        type(server.password, into: app.secureTextFields["signIn.password"], in: app)
        settle()
        snapshot("emby-sign-in")
        select(app.buttons["signIn.submit"], in: app)

        homeRow("Next Up", in: app)
        homeRow("Recently Added", in: app)
        XCTAssert(app.tabBars.buttons["Movies"].exists && app.tabBars.buttons["Shows"].exists, "the Emby libraries have no tabs")
        settle()
        snapshot("emby-home")

        openGrid("Movies", in: app)
        select(app.collectionViews["grid.Movies"].cells["Test Pattern"], in: app)
        XCTAssert(waitUntil(app.staticTexts["details.title"].label == "Test Pattern"), "details page did not open")
        let play = app.buttons["details.play"]
        XCTAssert(waitUntil(play.hasFocus), "Play should have focus when the page opens")
        settle()
        snapshot("emby-movie-details")
        let server = server!
        addTeardownBlock { try await server.markUnplayed(named: ["Test Pattern"]) }
        remote.press(.select)
        expectPlayer(playing: "Test Pattern", in: app)
        snapshot("emby-player")
        leavePlayer(returningTo: play, in: app)
        remote.press(.menu)

        // The app's session is the most recently active one from this Apple TV.
        let ours = try await appSessions().max { ($0["LastActivityDate"] as? String ?? "") < ($1["LastActivityDate"] as? String ?? "") }
        let deviceID = try XCTUnwrap(ours?["DeviceId"] as? String, "Emby lists no session for the app")

        openTab("Settings", showing: app.buttons["settings.signOut"], in: app)
        // Down from the tab bar lands on Customize, at the far right; up from there leaves the page.
        focus(app.buttons["look.preset.Zen"], in: app)
        select(app.buttons["settings.signOut"], in: app)
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Sign Out' AND identifier != 'settings.signOut'")).firstMatch
        XCTAssert(confirm.appears(within: 5), "no sign-out confirmation")
        settle()
        snapshot("emby-sign-out")
        select(confirm, in: app)

        XCTAssert(app.textFields["setup.address"].appears(within: 15), "sign-out did not return to setup")
        settle()
        snapshot("emby-signed-out")
        // Emby can list the session for a moment after the logout returns.
        var remaining = try await server.sessions().compactMap { $0["DeviceId"] as? String }
        for _ in 0..<10 where remaining.contains(deviceID) {
            try await Task.sleep(for: .milliseconds(500))
            remaining = try await server.sessions().compactMap { $0["DeviceId"] as? String }
        }
        XCTAssertFalse(remaining.contains(deviceID), "Emby still lists the app's session 5 s after sign-out")
    }

    private func appSessions() async throws -> [[String: Any]] {
        try await server.sessions().filter { $0["Client"] as? String == "Zen Media" && $0["DeviceName"] as? String == "Apple TV" }
    }

    /// Lets artwork fade in and focus animations end before a screenshot.
    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }
}
