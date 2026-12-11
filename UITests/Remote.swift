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
        XCTAssert(element.appears(within: 15), "\(element) never appeared", file: file, line: line)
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
        XCTAssert(app.keyboards.firstMatch.appears(within: 5), "no keyboard", file: file, line: line)
        app.typeText(text)
        remote.press(.menu)
    }

    /// Moves focus up to the tab bar and across to `name`, waits for tvOS to swap in
    /// the tab once focus rests on it (`content` appears), then moves back down into it.
    func openTab(_ name: String, showing content: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        focus(app.tabBars.buttons[name], in: app, file: file, line: line)
        XCTAssert(content.appears(within: 5), "tab \(name) did not open", file: file, line: line)
        remote.press(.down)
    }

    /// Menu until focus is back on `tab` in the tab bar.
    func backToTabBar(_ tab: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.tabBars.buttons[tab]
        for _ in 0..<4 where !button.hasFocus {
            remote.press(.menu)
            _ = waitUntil(button.hasFocus, timeout: 2)
        }
        XCTAssert(button.hasFocus, "Menu did not return to \(tab) in the tab bar", file: file, line: line)
    }

    /// Opens Settings at its categories, then selects each of `rows` in turn: the page a row opens,
    /// then a row on that page. Settings may still show a page from the last visit; Back closes it.
    func openSettings(_ rows: String..., in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let categories = app.buttons["settings.page.look"]
        let tabBarHasFocus = { app.tabBars.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists }
        focus(app.tabBars.buttons["Settings"], in: app, file: file, line: line)
        XCTAssert(waitUntil(app.staticTexts["settings.title"].exists || app.staticTexts["look.current"].exists, timeout: 5),
                  "Settings did not open", file: file, line: line)
        // Back with focus still on the tab bar would open Home, so only once it is in the page. A
        // press while the bar is still sliding in goes nowhere.
        for _ in 0..<3 where tabBarHasFocus() {
            remote.press(.down)
            _ = waitUntil(!tabBarHasFocus(), timeout: 1.5)
        }
        XCTAssertFalse(tabBarHasFocus(), "focus did not move down into Settings", file: file, line: line)
        _ = waitUntil(categories.exists, timeout: 1)
        for _ in 0..<4 where !categories.exists && !tabBarHasFocus() {
            remote.press(.menu)
            _ = waitUntil(categories.exists, timeout: 2)
        }
        XCTAssert(categories.exists, "Back did not return Settings to its categories", file: file, line: line)
        for row in rows {
            select(app.buttons[row], in: app, file: file, line: line)
        }
    }

    /// Settings → Look → Preset: applies the preset `name`.
    func applyPreset(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        openSettings("settings.page.look", "look.preset", in: app, file: file, line: line)
        select(app.buttons["look.preset.\(name)"], in: app, file: file, line: line)
        let preset = app.buttons["look.preset"]
        XCTAssert(waitUntil((preset.value as? String) == name, timeout: 5),
                  "choosing \(name) did not apply it; Preset reads \(preset.exists ? preset.value ?? "nothing" : "nothing")", file: file, line: line)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    /// Settings → Requests: signs in to Seerr with Quick Connect, which the app's own Jellyfin
    /// session approves, and leaves focus in Settings.
    func signInToSeerr(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        openSettings("settings.page.requests", in: app, file: file, line: line)
        select(app.buttons["seerr.signIn"], in: app, file: file, line: line)
        let error = app.staticTexts["seerr.error"]
        XCTAssert(app.descendants(matching: .any)["seerr.status"].appears(within: 30),
                  "Seerr Quick Connect never signed in\(error.exists ? ": \(error.label)" : "")", file: file, line: line)
        // Discover joins the tab bar, which draws Settings' page again.
        XCTAssert(app.tabBars.buttons["Discover"].appears(within: 5), "no Discover in the tab bar", file: file, line: line)
        RunLoop.current.run(until: Date().addingTimeInterval(1))
    }

    /// Opens library `name`'s tab and, unless the tab already shows it, its full grid through the
    /// page's All button. Returns the grid.
    @discardableResult
    func openGrid(_ name: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let grid = app.collectionViews["grid.\(name)"]
        let all = app.buttons["library.\(name).all"]
        focus(app.tabBars.buttons[name], in: app, file: file, line: line)
        XCTAssert(waitUntil(grid.exists || all.exists, timeout: 5), "tab \(name) did not open", file: file, line: line)
        if grid.exists {
            remote.press(.down)
        } else {
            select(all, in: app, file: file, line: line)
            XCTAssert(grid.appears(within: 10), "All did not open the \(name) grid", file: file, line: line)
        }
        return grid
    }

    /// Home's row `name`, once it is on screen. Home builds rows only as they near the screen
    /// and the hero banner fills the top of it, so this moves focus down Home until the row is built.
    @discardableResult
    func homeRow(_ name: String, in app: XCUIApplication, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let row = app.otherElements["home.\(name)"]
        let home = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'home.'")).firstMatch
        let deadline = Date().addingTimeInterval(timeout)
        while !row.exists, Date() < deadline {
            if home.exists { remote.press(.down) }
            _ = waitUntil(row.exists, timeout: 1.5)
        }
        XCTAssert(row.exists, "Home never showed \(name)", file: file, line: line)
        return row
    }

    /// From the setup screen: types the address, starts Quick Connect, then signs in
    /// with the password instead. `atSetup` runs once the address is typed.
    func signInWithPassword(to server: TestServer, in app: XCUIApplication, atSetup: () -> Void = {}) {
        let address = app.textFields["setup.address"]
        XCTAssert(address.appears(within: 10), "setup did not show")
        type(server.url, into: address, in: app)
        atSetup()
        select(app.buttons["setup.connect"], in: app)
        XCTAssert(app.staticTexts["quickConnect.code"].appears(within: 15), "Quick Connect did not start")
        select(app.buttons["setup.usePassword"], in: app)
        type(server.user, into: app.textFields["signIn.username"], in: app)
        type(server.password, into: app.secureTextFields["signIn.password"], in: app)
        select(app.buttons["signIn.submit"], in: app)
    }

    /// Launches the app signed in to `server` (`-ZenAccount`), past setup: for the tests that
    /// are not about signing in.
    func launchSignedIn(_ app: XCUIApplication, to server: TestServer, file: StaticString = #filePath, line: UInt = #line) {
        guard let account = server.account else {
            return XCTFail("the server's .env has no JELLYFIN_SERVER_ID; run scripts/test-server/up.sh", file: file, line: line)
        }
        app.launchArguments += ["-ZenAccount", account]
        app.launch()
    }

    /// The player is up and playing `title`: Select shows its transport bar.
    func expectPlayer(playing title: String?, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let transport = app.descendants(matching: .any)["player.transport"]
        for _ in 0..<6 {
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
            if transport.exists { break }
            remote.press(.select)
        }
        XCTAssert(transport.appears(within: 5), "the player never showed its transport bar", file: file, line: line)
        if let title {
            let shown = app.descendants(matching: .any)["player.title"].label
            XCTAssert(shown.contains(title), "expected the player on \(title), got \(shown)", file: file, line: line)
        }
    }

    /// Menu until the player has closed and the details page has focus again.
    func leavePlayer(returningTo play: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<4 where !play.hasFocus {
            remote.press(.menu)
            _ = waitUntil(play.hasFocus, timeout: 3)
        }
        XCTAssert(play.hasFocus, "the player did not close back to the details page", file: file, line: line)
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

extension XCUIElement {
    /// Waits up to `timeout` for the element to exist. Use it instead of `waitForExistence`, which
    /// checks about once a second, so even an element already on screen costs a second.
    @MainActor
    func appears(within timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !exists {
            guard Date() < deadline else { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return true
    }
}

/// A local Jellyfin or Emby from scripts/test-server. The run scripts pass its .env files
/// as TEST_RUNNER_ variables, which reach the test process without that prefix.
struct TestServer: Sendable {
    enum Kind { case jellyfin, emby }
    let kind: Kind
    let url: String
    let user: String
    let password: String
    let userID: String?
    let token: String?
    var serverID: String?
    var serverName: String?

    /// The main test server (scripts/test-server/up.sh), signed in as this run's user: zen, or
    /// zen-wN on the Nth of scripts/ui-test.sh's parallel workers.
    static var main: TestServer? { load(.jellyfin, prefix: "JELLYFIN_") }
    /// The 425-movie server (scripts/test-server/bulk-up.sh).
    static var bulk: TestServer? { load(.jellyfin, prefix: "BULK_JELLYFIN_") }
    /// The bulk server from the environment (scripts/perf-ui.sh) or from the .env bulk-up.sh writes.
    static var bulkOrLocal: TestServer? {
        if let server = TestServer.bulk { return server }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        guard let text = try? String(contentsOf: root.appending(path: "scripts/test-server/bulk/.env"), encoding: .utf8) else { return nil }
        let env = Dictionary(text.split(separator: "\n").compactMap { line -> (String, String)? in
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            return parts.count == 2 ? (parts[0], parts[1]) : nil
        }, uniquingKeysWith: { $1 })
        guard let url = env["JELLYFIN_URL"], let user = env["JELLYFIN_USER"], let password = env["JELLYFIN_PASSWORD"] else { return nil }
        return TestServer(
            kind: .jellyfin, url: url, user: user, password: password, userID: env["JELLYFIN_USER_ID"], token: env["JELLYFIN_TOKEN"],
            serverID: env["JELLYFIN_SERVER_ID"], serverName: env["JELLYFIN_SERVER_NAME"]
        )
    }

    /// The Emby server (scripts/test-server/emby-up.sh).
    static var emby: TestServer? { load(.emby, prefix: "EMBY_") }

    private static func load(_ kind: Kind, prefix: String) -> TestServer? {
        let env = ProcessInfo.processInfo.environment
        guard let url = env[prefix + "URL"], let user = env[prefix + "USER"], let password = env[prefix + "PASSWORD"] else { return nil }
        return TestServer(
            kind: kind, url: url, user: user, password: password, userID: env[prefix + "USER_ID"], token: env[prefix + "TOKEN"],
            serverID: env[prefix + "SERVER_ID"], serverName: env[prefix + "SERVER_NAME"]
        )
    }

    /// The app's stored `Account` for this user, as JSON for `-ZenAccount`.
    var account: String? {
        guard let serverID, let userID, let token else { return nil }
        let account: [String: String] = [
            "kind": kind == .jellyfin ? "jellyfin" : "emby", "server": serverID, "serverName": serverName ?? "",
            "baseURL": url, "user": userID, "userName": user, "token": token,
        ]
        return String(decoding: try! JSONSerialization.data(withJSONObject: account), as: UTF8.self)
    }

    /// Approves a Quick Connect code as the signed-in admin, as the Jellyfin web app would.
    func authorizeQuickConnect(_ code: String) async throws {
        _ = try await send("POST", "/QuickConnect/Authorize?code=\(code)")
    }

    /// Puts back the watched state a test changed by playing: unplayed, no resume point.
    func markUnplayed(named names: [String]) async throws {
        let userID = try XCTUnwrap(userID, "the server's .env has no user id")
        let data = try await send("GET", "/Items?userId=\(userID)&recursive=true&includeItemTypes=Movie,Episode")
        let items = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["Items"] as? [[String: Any]] ?? []
        for case let id as String in items.filter({ names.contains($0["Name"] as? String ?? "") }).map({ $0["Id"] }) {
            let path = switch kind {
            case .jellyfin: "/UserPlayedItems/\(id)?userId=\(userID)"
            case .emby: "/Users/\(userID)/PlayedItems/\(id)"
            }
            _ = try await send("DELETE", path)
        }
    }

    /// Whether the user has watched the `type` item (Series, Season, Episode, Movie) named `name`
    /// in `series`, as the server says.
    func isPlayed(_ type: String, named name: String, in series: String? = nil) async throws -> Bool {
        try await item(type, named: name, in: series)["UserData"].flatMap { ($0 as? [String: Any])?["Played"] as? Bool } ?? false
    }

    /// Marks an item played or unplayed on the server, as another client would.
    func setPlayed(_ played: Bool, _ type: String, named name: String, in series: String? = nil) async throws {
        let userID = try XCTUnwrap(userID, "the server's .env has no user id")
        let found = try await item(type, named: name, in: series)
        let id = try XCTUnwrap(found["Id"] as? String)
        let path = switch kind {
        case .jellyfin: "/UserPlayedItems/\(id)?userId=\(userID)"
        case .emby: "/Users/\(userID)/PlayedItems/\(id)"
        }
        _ = try await send(played ? "POST" : "DELETE", path)
    }

    private func item(_ type: String, named name: String, in series: String?) async throws -> [String: Any] {
        let userID = try XCTUnwrap(userID, "the server's .env has no user id")
        let data = try await send("GET", "/Items?userId=\(userID)&recursive=true&includeItemTypes=\(type)")
        let items = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["Items"] as? [[String: Any]] ?? []
        let match = items.first { $0["Name"] as? String == name && (series == nil || $0["SeriesName"] as? String == series) }
        return try XCTUnwrap(match, "the server has no \(type) named \(name)")
    }

    /// The sessions the server lists now, as its `/Sessions` JSON.
    func sessions() async throws -> [[String: Any]] {
        try JSONSerialization.jsonObject(with: await send("GET", "/Sessions")) as? [[String: Any]] ?? []
    }

    private func send(_ method: String, _ path: String) async throws -> Data {
        let token = try XCTUnwrap(token, "the server's .env has no token")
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
