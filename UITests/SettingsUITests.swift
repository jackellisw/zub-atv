import XCTest

/// Settings laid out the way Infuse lays its out: categories, each opening a page of rows with
/// the value on the right and a pane describing the focused row. Each test starts signed in with
/// the look reset (`-reset`).
@MainActor
final class SettingsUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        app.launchArguments = ["-reset"]
    }

    /// Every level: the categories with their values, a page of each row kind, a picker's
    /// options, and a switch that flips in place. Photographs each.
    func testEveryLevel() throws {
        launchSignedIn(app, to: server)
        XCTAssert(app.buttons["home.hero"].appears(within: 30), "no hero banner on Home")

        openSettings(in: app)
        let look = app.buttons["settings.page.look"]
        XCTAssertEqual(look.value as? String, "Zen", "Look should read the active preset")
        XCTAssertEqual(app.buttons["settings.page.themeMusic"].value as? String, "Medium")
        focus(look, in: app)
        XCTAssert(waitUntil(self.pane.contains("Look")), "the pane should describe Look, reads \(pane)")
        settle()
        snapshot("settings-root")

        select(look, in: app)
        let preset = app.buttons["look.preset"]
        XCTAssert(preset.appears(within: 5), "Look did not open")
        focus(preset, in: app)
        settle()
        snapshot("settings-look")
        remote.press(.select)
        XCTAssert(app.buttons["look.preset.Cinema"].appears(within: 5), "the presets did not open")
        XCTAssert(app.buttons["look.preset.Zen"].isSelected, "Zen should be ticked")
        settle()
        snapshot("settings-look-presets")
        select(app.buttons["look.preset.Cinema"], in: app)
        XCTAssert(waitUntil(preset.value as? String == "Cinema"), "choosing Cinema did not apply it; Preset reads \(preset.value ?? "")")
        remote.press(.menu)
        XCTAssert(waitUntil(look.hasFocus), "Back should return to Look")
        XCTAssertEqual(look.value as? String, "Cinema")

        let themeMusic = app.buttons["settings.page.themeMusic"]
        select(themeMusic, in: app)
        let toggle = app.buttons["settings.themeMusic"]
        select(toggle, in: app)
        XCTAssert(waitUntil(toggle.value as? String == "Off"), "Theme Music did not turn off")
        settle()
        snapshot("settings-theme-music")
        remote.press(.select)
        XCTAssert(waitUntil(toggle.value as? String == "On"), "Theme Music did not turn back on")

        openSettings("settings.page.topBar", in: app)
        XCTAssertEqual(app.buttons["settings.topBar.Movies"].value as? String, "On")
        settle()
        snapshot("settings-top-bar")

        openSettings("settings.page.account", in: app)
        focus(app.buttons["settings.signOut"], in: app)
        settle()
        snapshot("settings-account")

        openSettings("settings.page.requests", in: app)
        XCTAssert(app.textFields["seerr.address"].exists, "Requests has no address")
        focus(app.buttons["seerr.signIn"], in: app)
        settle()
        snapshot("settings-requests")

        openSettings("settings.page.addons", in: app)
        XCTAssert(app.textFields["addons.link"].exists, "Addons has no link field")
        settle()
        snapshot("settings-addons")
    }

    /// What the pane beside the rows says.
    private var pane: String {
        app.descendants(matching: .any)["settings.pane"].label
    }

    private func settle() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.5))
    }
}
