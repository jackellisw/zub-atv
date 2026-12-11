import XCTest

/// Every image on screen has at least the pixels it covers on a 4K TV, focused cards included.
/// The app, launched with `-image-check`, checks each image it draws against its size on screen
/// and shows the tally in a corner (App/Sources/Shared/ImageCheck.swift); these tests walk the
/// screens and read it. An image whose source has fewer pixels is counted apart and allowed.
@MainActor
final class ImageQualityUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["-reset", "-image-check"]
    }

    /// Home, the Movies page, the full grid and a details page, in looks that cover the lift
    /// (Zen, Cinema), small posters (Compact) and the growing border (Paramount+ Style).
    func testScreensOnTheTestServer() throws {
        let server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
        launchSignedIn(app, to: server)
        homeRow("Recently Added", in: app)

        for preset in ["Zen", "Cinema", "Compact", "Paramount+ Style"] {
            let name = "image-\(preset.lowercased().prefix { $0.isLetter })"
            applyPreset(preset, in: app)

            // Home: a focused card on Next Up (stills) and on Recently Added (posters).
            focus(app.tabBars.buttons["Home"], in: app)
            focus(secondCard(of: homeRow("Next Up", in: app)), in: app)
            settle()
            snapshot("\(name)-home-next-up")
            focus(secondCard(of: homeRow("Recently Added", in: app)), in: app)
            settle()
            snapshot("\(name)-home")
            expectSharp("\(preset) Home")

            openTab("Movies", showing: app.buttons["library.Movies.all"], in: app)
            let row = app.otherElements["library.Movies.Recently Added"]
            focus(row.buttons.firstMatch, in: app)
            settle()
            expectSharp("\(preset) Movies page")

            let movies = openGrid("Movies", in: app)
            // Lets the push finish, so the first arrow press moves focus inside the grid.
            settle()
            focus(movies.cells["Test Pattern"], in: app)
            settle()
            snapshot("\(name)-grid")
            expectSharp("\(preset) Movies grid")

            remote.press(.select)
            XCTAssert(waitUntil(app.staticTexts["details.title"].label == "Test Pattern"), "details page did not open")
            settle()
            expectSharp("\(preset) details")
            let cast = app.otherElements["details.cast"].buttons.firstMatch
            focus(cast, in: app)
            settle()
            expectSharp("\(preset) details cast")
            // Back from the rows returns to Play, then leaves.
            remote.press(.menu)
            XCTAssert(waitUntil(app.buttons["details.play"].hasFocus), "Menu did not return to Play")
            remote.press(.menu)
            XCTAssert(waitUntil(movies.cells["Test Pattern"].hasFocus), "Menu did not return to the grid")
            // Back to the Movies page, which the next look's visit starts from.
            remote.press(.menu)
            XCTAssert(app.buttons["library.Movies.all"].appears(within: 5), "Menu did not return to the Movies page")
        }
    }

    /// The 425-movie server: the full grid scrolled with focus moving through it, and a details
    /// page with a logo, which the main test server's titles do not have.
    func testBulkGridAndDetails() throws {
        guard let server = TestServer.bulkOrLocal else {
            throw XCTSkip("no 425-movie server; run scripts/test-server/bulk-up.sh")
        }
        launchSignedIn(app, to: server)
        XCTAssert(app.tabBars.buttons["Movies"].appears(within: 30))
        let grid = openGrid("Movies", in: app)
        XCTAssert(waitUntil(app.staticTexts["grid.count"].label == "425", timeout: 120), "sync never reached 425 movies")
        focus(grid.cells.firstMatch, in: app)
        for _ in 0..<6 { remote.press(.down) }
        settle()
        snapshot("image-bulk-grid")
        expectSharp("bulk grid")

        remote.press(.select)
        XCTAssert(app.buttons["details.play"].appears(within: 10), "details page did not open")
        settle(4)
        snapshot("image-bulk-details")
        expectSharp("bulk details")
    }

    // MARK: Steps

    /// The app's tally: some images checked, none drawn larger than the pixels the app asked for.
    private func expectSharp(_ screen: String, file: StaticString = #filePath, line: UInt = #line) {
        let report = app.staticTexts["image-check"]
        XCTAssert(report.appears(within: 5), "no image-check tally; is this a Debug build launched with -image-check?", file: file, line: line)
        let counts = report.label.split(separator: " ").compactMap { Int($0) }
        XCTAssertEqual(counts.count, 3, "unexpected tally \(report.label)", file: file, line: line)
        guard counts.count == 3 else { return }
        print("image-check after \(screen): \(report.label)")
        XCTAssertGreaterThan(counts[0], 0, "no images checked by \(screen)", file: file, line: line)
        XCTAssertEqual(counts[1], 0, "undersized images by \(screen):\n\(report.value as? String ?? "")", file: file, line: line)
    }

    /// The row's second card from the left, by its name. Not `element(boundBy: 1)`: a card that
    /// grows on focus starts higher, which puts it first in the order, so "second" would change
    /// each time focus moved.
    private func secondCard(of row: XCUIElement) -> XCUIElement {
        let cards = row.buttons.allElementsBoundByIndex.sorted { $0.frame.minX < $1.frame.minX }
        return cards.count > 1 ? row.buttons[cards[1].label] : row.buttons.firstMatch
    }

    private func settle(_ seconds: TimeInterval = 1.5) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
