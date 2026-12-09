import XCTest

/// Home as the owner's reference draws it (docs/design/hero-reference.png), in every built-in
/// look, against the local test servers: a banner over three quarters of the screen with the
/// first row peeking in below, Continue Watching and Next Up as stills, posters everywhere else,
/// cards the same short distance apart, and a background that wears the banner's colour.
@MainActor
final class HomeLookUITests: XCTestCase {
    private let app = XCUIApplication()
    private var server: TestServer!
    private var hero: XCUIElement { app.buttons["home.hero"] }

    /// Each built-in's id, and the name its screenshots take.
    private static let looks = [
        ("zen", "zen"), ("cinema", "cinema"), ("compact", "compact"), ("netflix-style", "netflix"),
        ("appletv-style", "appletv"), ("max-style", "max"), ("paramount-style", "paramount"),
    ]

    override func setUpWithError() throws {
        continueAfterFailure = false
        server = try XCTUnwrap(TestServer.main, "run through scripts/ui-test.sh, which passes scripts/test-server/.env")
    }

    /// Each look launched straight onto Home and photographed as it first shows, then its rows.
    func testHomeInEveryLook() throws {
        var gaps: [String: CGFloat] = [:]
        for (id, name) in Self.looks {
            app.terminate()
            app.launchArguments = ["-reset", "-image-check", "-ZenLook", id]
            launchSignedIn(app, to: server)
            XCTAssert(hero.appears(within: 30), "\(name): no hero banner on Home")
            let nextUp = app.otherElements["home.Next Up"]
            XCTAssert(nextUp.appears(within: 30), "\(name): Next Up should peek in under the banner")
            // The backdrop and its glass fade in once loaded.
            settle(3)
            snapshot("home-look-\(name)")

            let screen = app.windows.firstMatch.frame
            XCTAssertGreaterThan(nextUp.frame.minY, screen.height * 0.72, "\(name): the banner should cover about three quarters of the screen")
            XCTAssertLessThan(nextUp.frame.minY, screen.height * 0.88, "\(name): the first row should peek in below the banner")
            let stills = nextUp.buttons.allElementsBoundByIndex.map(\.frame)
            XCTAssertFalse(stills.isEmpty, "\(name): Next Up has no cards")
            XCTAssert(stills.allSatisfy { $0.width > $0.height * 1.2 }, "\(name): Next Up should be stills, not \(stills)")

            // Under the side menu the app opens with the menu focused; Right goes into the page.
            if app.collectionViews["Sidebar"].exists {
                remote.press(.right)
                settle(1)
            }
            // Home's rows are all built at once, so the row is there before focus goes near it.
            let recent = homeRow("Recently Added", in: app)
            _ = waitUntil(recent.buttons.count >= 3, timeout: 10)
            let first = recent.buttons.allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX }
            focus(recent.buttons[try XCTUnwrap(first?.label)], in: app)
            settle(1.5)
            snapshot("home-look-\(name)-rows")
            let posters = recent.buttons.allElementsBoundByIndex.map(\.frame).sorted { $0.minX < $1.minX }
            XCTAssertGreaterThanOrEqual(posters.count, 3, "\(name): Recently Added should hold at least three cards")
            XCTAssert(posters.allSatisfy { $0.height > $0.width }, "\(name): Recently Added should be posters, not \(posters)")
            // The second and third cards: the first has focus and may have grown.
            gaps[name] = posters[2].minX - posters[1].maxX
            expectSharp(name)
        }
        let gap = try XCTUnwrap(gaps["zen"])
        XCTAssertLessThanOrEqual(gap, 36, "cards should sit close together, not \(gap) points apart")
        for (name, other) in gaps {
            XCTAssertEqual(other, gap, accuracy: 1, "\(name) spaces its cards \(other) points apart, Zen \(gap)")
        }
    }

    /// Signed in to Seerr, the banner shows trending titles, each with its own backdrop; when it
    /// moves on, the background behind the rows changes colour with it.
    func testGlassTakesTheBannersColour() async throws {
        _ = try await SeerrTestServer.ready()
        app.launchArguments = ["-reset", "-image-check"]
        launchSignedIn(app, to: server)
        XCTAssert(hero.appears(within: 30), "no hero banner on Home")
        openTab("Settings", showing: app.textFields["seerr.address"], in: app)
        select(app.buttons["seerr.signIn"], in: app)
        XCTAssert(app.staticTexts["seerr.status"].appears(within: 30), "Seerr Quick Connect never signed in")
        openTab("Home", showing: hero, in: app)
        // Trending titles replace the library's; their position reads "1 of 8".
        XCTAssert(waitUntil((self.hero.value as? String ?? "").hasSuffix("of 8"), timeout: 30), "no trending titles: \(hero.value ?? "")")
        focus(app.tabBars.buttons["Home"], in: app)
        settle(3)
        let first = hero.label
        let before = glassColour()
        snapshot("home-look-hero")
        XCTAssertGreaterThan(distance(before, Self.graphite), 0.03, "the background should take the banner's colour, not stay \(before)")

        // Moving on by itself, the banner and the background crossfade to the next title.
        XCTAssert(waitUntil(self.hero.label != first, timeout: 12), "the banner did not move on from \(first)")
        settle(2)
        snapshot("home-look-hero-advanced")
        var colours = [before, glassColour()]
        // Two titles in a row can share a colour; one of the next few will not.
        for _ in 0..<3 where colours.allSatisfy({ distance($0, before) < 0.03 }) {
            let shown = hero.label
            XCTAssert(waitUntil(self.hero.label != shown, timeout: 12), "the banner did not move on from \(shown)")
            settle(2)
            colours.append(glassColour())
        }
        XCTAssert(colours.contains { distance($0, before) >= 0.03 }, "the background kept one colour across titles: \(colours)")

        // Focused, it holds still and shows its chevrons; right moves it on.
        remote.press(.down)
        XCTAssert(waitUntil(self.hero.hasFocus, timeout: 5), "Down from the tab bar should focus the banner")
        let held = hero.label
        remote.press(.right)
        XCTAssert(waitUntil(self.hero.label != held, timeout: 3), "right should show the next title")
        settle(2)
        snapshot("home-look-hero-focused")
        expectSharp("trending banner")
    }

    // MARK: Steps

    /// The palette's own background, which the glass replaces.
    private static let graphite = (0.039, 0.051, 0.071)

    /// The colour of the screen's left margin near its foot: glass alone, clear of the banner's
    /// backdrop and of the cards.
    private func glassColour() -> (Double, Double, Double) {
        guard let image = XCUIScreen.main.screenshot().image.cgImage else { return (0, 0, 0) }
        let scale = CGFloat(image.width) / app.windows.firstMatch.frame.width
        guard let patch = image.cropping(to: CGRect(x: 12 * scale, y: 1000 * scale, width: 40 * scale, height: 50 * scale)) else { return (0, 0, 0) }
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        pixel.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            context?.interpolationQuality = .medium
            context?.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }

    private func distance(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        ((a.0 - b.0) * (a.0 - b.0) + (a.1 - b.1) * (a.1 - b.1) + (a.2 - b.2) * (a.2 - b.2)).squareRoot()
    }

    /// No image on screen is drawn larger than its pixels (ImageQualityUITests has the details).
    private func expectSharp(_ screen: String, file: StaticString = #filePath, line: UInt = #line) {
        let report = app.staticTexts["image-check"]
        XCTAssert(report.appears(within: 5), "no image-check tally; is this a Debug build launched with -image-check?", file: file, line: line)
        let counts = report.label.split(separator: " ").compactMap { Int($0) }
        XCTAssertEqual(counts.count, 3, "unexpected tally \(report.label)", file: file, line: line)
        XCTAssertEqual(counts.dropFirst().first, 0, "undersized images on \(screen):\n\(report.value as? String ?? "")", file: file, line: line)
    }

    private func settle(_ seconds: TimeInterval = 1.5) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}
