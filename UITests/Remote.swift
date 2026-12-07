import XCTest

/// Moving focus the way a person does, with the Siri Remote.
@MainActor
extension XCTestCase {
    var remote: XCUIRemote { .shared }

    /// The innermost element that has focus now.
    func focused(in app: XCUIApplication) -> XCUIElement? {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).allElementsBoundByIndex.last
    }

    /// Presses arrows toward `element` until it has focus: up or down first, then
    /// sideways, and sideways at once when an up or down press went nowhere.
    func focus(_ element: XCUIElement, in app: XCUIApplication, maxPresses: Int = 40, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssert(element.waitForExistence(timeout: 15), "\(element) never appeared", file: file, line: line)
        var stuck: CGRect?
        for _ in 0..<maxPresses {
            if element.hasFocus { return }
            guard let from = focused(in: app)?.frame else {
                remote.press(.down)
                continue
            }
            let to = element.frame
            let sideways: XCUIRemote.Button = to.midX > from.midX ? .right : .left
            let direction: XCUIRemote.Button =
                if from == stuck { sideways }
                else if to.minY >= from.maxY - 2 { .down }
                else if to.maxY <= from.minY + 2 { .up }
                else { sideways }
            stuck = direction == .up || direction == .down ? from : nil
            remote.press(direction)
        }
        XCTAssert(element.hasFocus, "could not move focus to \(element)", file: file, line: line)
    }

    /// Focuses `element` and presses Select.
    func select(_ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        focus(element, in: app, file: file, line: line)
        remote.press(.select)
    }

    /// Types into a text field through the tvOS keyboard, then returns to the form.
    func type(_ text: String, into field: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        select(field, in: app, file: file, line: line)
        XCTAssert(app.keyboards.firstMatch.waitForExistence(timeout: 5), "no keyboard", file: file, line: line)
        app.typeText(text)
        remote.press(.menu)
    }

    /// Moves focus up to the tab bar and across to `name`, waits for tvOS to swap in
    /// the tab once focus rests on it (`content` appears), then moves back down into it.
    func openTab(_ name: String, showing content: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        focus(app.tabBars.buttons[name], in: app, file: file, line: line)
        XCTAssert(content.waitForExistence(timeout: 5), "tab \(name) did not open", file: file, line: line)
        remote.press(.down)
    }

    /// A full-screen screenshot kept in the result bundle; scripts/ui-test.sh exports it.
    func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func waitUntil(_ condition: @autoclosure () -> Bool, timeout: TimeInterval = 15) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }
}

/// The local Jellyfin from scripts/test-server. scripts/ui-test.sh passes its .env
/// as TEST_RUNNER_ variables, which reach the test process without the prefix.
struct TestServer {
    let url: String
    let user: String
    let password: String
    let token: String

    static var current: TestServer? {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["JELLYFIN_URL"], let user = env["JELLYFIN_USER"],
              let password = env["JELLYFIN_PASSWORD"], let token = env["JELLYFIN_TOKEN"] else { return nil }
        return TestServer(url: url, user: user, password: password, token: token)
    }

    /// Approves a Quick Connect code as the signed-in admin, as the Jellyfin web app would.
    func authorizeQuickConnect(_ code: String) async throws {
        var request = URLRequest(url: URL(string: "\(url)/QuickConnect/Authorize?code=\(code)")!)
        request.httpMethod = "POST"
        request.setValue(
            "MediaBrowser Client=\"Zen UI tests\", Device=\"tests\", DeviceId=\"zen-ui-tests\", Version=\"1\", Token=\"\(token)\"",
            forHTTPHeaderField: "Authorization"
        )
        let (_, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse, userInfo: ["status": status]) }
    }
}
