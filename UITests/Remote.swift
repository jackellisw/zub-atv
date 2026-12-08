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
        XCTAssert(element.hasFocus, "could not move focus to \(element) (\(element.frame)); focus is on \(focused(in: app)?.debugDescription ?? "nothing")", file: file, line: line)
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

    /// From the setup screen: types the address, starts Quick Connect, then signs in
    /// with the password instead. `atSetup` runs once the address is typed.
    func signInWithPassword(to server: TestServer, in app: XCUIApplication, atSetup: () -> Void = {}) {
        let address = app.textFields["setup.address"]
        XCTAssert(address.waitForExistence(timeout: 10), "setup did not show")
        type(server.url, into: address, in: app)
        atSetup()
        select(app.buttons["setup.connect"], in: app)
        XCTAssert(app.staticTexts["quickConnect.code"].waitForExistence(timeout: 15), "Quick Connect did not start")
        select(app.buttons["setup.usePassword"], in: app)
        type(server.user, into: app.textFields["signIn.username"], in: app)
        type(server.password, into: app.secureTextFields["signIn.password"], in: app)
        select(app.buttons["signIn.submit"], in: app)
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

/// A local Jellyfin from scripts/test-server. The run scripts pass its .env as
/// TEST_RUNNER_ variables, which reach the test process without that prefix.
struct TestServer: Sendable {
    let url: String
    let user: String
    let password: String
    let userID: String?
    let token: String?

    /// The main test server (scripts/test-server/up.sh).
    static var main: TestServer? { load(prefix: "") }
    /// The 425-movie server (scripts/test-server/bulk-up.sh).
    static var bulk: TestServer? { load(prefix: "BULK_") }

    private static func load(prefix: String) -> TestServer? {
        let env = ProcessInfo.processInfo.environment
        guard let url = env[prefix + "JELLYFIN_URL"], let user = env[prefix + "JELLYFIN_USER"],
              let password = env[prefix + "JELLYFIN_PASSWORD"] else { return nil }
        return TestServer(url: url, user: user, password: password, userID: env[prefix + "JELLYFIN_USER_ID"], token: env[prefix + "JELLYFIN_TOKEN"])
    }

    /// Approves a Quick Connect code as the signed-in admin, as the Jellyfin web app would.
    func authorizeQuickConnect(_ code: String) async throws {
        _ = try await send("POST", "/QuickConnect/Authorize?code=\(code)")
    }

    /// Puts back the watched state a test changed by playing: unplayed, no resume point.
    func markUnplayed(named names: [String]) async throws {
        let userID = try XCTUnwrap(userID, "the server's .env has no JELLYFIN_USER_ID")
        let data = try await send("GET", "/Items?userId=\(userID)&recursive=true&includeItemTypes=Movie,Episode")
        let items = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["Items"] as? [[String: Any]] ?? []
        for case let id as String in items.filter({ names.contains($0["Name"] as? String ?? "") }).map({ $0["Id"] }) {
            _ = try await send("DELETE", "/UserPlayedItems/\(id)?userId=\(userID)")
        }
    }

    private func send(_ method: String, _ path: String) async throws -> Data {
        let token = try XCTUnwrap(token, "the server's .env has no JELLYFIN_TOKEN")
        var request = URLRequest(url: URL(string: url + path)!)
        request.httpMethod = method
        request.setValue(
            "MediaBrowser Client=\"Zen UI tests\", Device=\"tests\", DeviceId=\"zen-ui-tests\", Version=\"1\", Token=\"\(token)\"",
            forHTTPHeaderField: "Authorization"
        )
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse, userInfo: ["status": status]) }
        return data
    }
}
