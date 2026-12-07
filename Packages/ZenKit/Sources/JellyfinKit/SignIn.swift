import Foundation
import ZenCore

/// A Jellyfin server that answered `/System/Info/Public`, ready to sign in to.
public struct ServerInfo: Hashable, Codable, Sendable {
    public var id: ServerID
    public var name: String
    public var version: String?
    public var url: URL
    public init(id: ServerID, name: String, version: String?, url: URL) {
        self.id = id; self.name = name; self.version = version; self.url = url
    }
}

/// Where Quick Connect stands. The stream that carries it ends after `.authenticated`.
public enum QuickConnectState: Hashable, Sendable {
    /// Show `code`; the user approves it in another signed-in Jellyfin app. A new code
    /// replaces an expired one, so the screen shows whichever code came last.
    case waiting(code: String)
    case authenticated(Account)
}

/// Finding a server and getting an `Account` from it. Separate from `MediaServer`,
/// which starts once an account exists.
public struct JellyfinSignIn: Sendable {
    public let device: JellyfinDevice
    let session: URLSession

    public init(device: JellyfinDevice, session: URLSession = .shared) {
        self.device = device; self.session = session
    }

    /// Checks a hand-typed address: `host` or `host:port`, with or without a scheme and a
    /// path. Without a port it tries Jellyfin's usual ports and the scheme's default.
    public func checkAddress(_ text: String) async throws -> ServerInfo {
        let candidates = Self.candidates(for: text)
        guard !candidates.isEmpty else { throw JellyfinError.invalidAddress(text) }
        var firstError: Error?
        for url in candidates {
            do { return try await serverInfo(at: url) } catch { firstError = firstError ?? error }
        }
        throw firstError!
    }

    public func signIn(to server: ServerInfo, username: String, password: String) async throws -> Account {
        let result: AuthenticationResultDTO = try await connection(server).post(
            "/Users/AuthenticateByName", body: AuthenticateByNameDTO(Username: username, Pw: password)
        )
        return account(result, server: server)
    }

    /// Initiate, show the code, poll until another device approves it, then exchange the
    /// secret for an account. Cancel by dropping the stream.
    public func quickConnect(to server: ServerInfo, pollEvery interval: Duration = .seconds(3)) -> AsyncThrowingStream<QuickConnectState, Error> {
        let connection = connection(server)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var request = try await Self.initiate(connection)
                    continuation.yield(.waiting(code: request.Code))
                    while true {
                        try await Task.sleep(for: interval)
                        do {
                            request = try await connection.get("/QuickConnect/Connect", ["secret": request.Secret])
                        } catch JellyfinError.http(status: 404) {
                            // Requests expire after ten minutes; start over with a fresh code.
                            request = try await Self.initiate(connection)
                            continuation.yield(.waiting(code: request.Code))
                            continue
                        }
                        guard request.Authenticated else { continue }
                        let result: AuthenticationResultDTO = try await connection.post(
                            "/Users/AuthenticateWithQuickConnect", body: QuickConnectSecretDTO(Secret: request.Secret)
                        )
                        continuation.yield(.authenticated(account(result, server: server)))
                        continuation.finish()
                        return
                    }
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func initiate(_ connection: Connection) async throws -> QuickConnectResultDTO {
        do {
            return try await connection.post("/QuickConnect/Initiate")
        } catch JellyfinError.unauthorized {
            throw JellyfinError.quickConnectDisabled
        }
    }

    func serverInfo(at url: URL) async throws -> ServerInfo {
        var connection = Connection(baseURL: url, device: device, token: nil, session: session)
        connection.timeout = 5
        let data: Data
        do { data = try await connection.send("GET", "/System/Info/Public") } catch JellyfinError.http {
            throw JellyfinError.notJellyfin(url)
        }
        guard let info = try? Wire.decode(PublicSystemInfoDTO.self, from: data),
              info.ProductName?.contains("Jellyfin") ?? true
        else { throw JellyfinError.notJellyfin(url) }
        return ServerInfo(id: ServerID(rawValue: info.Id), name: info.ServerName ?? url.host() ?? "Jellyfin", version: info.Version, url: url)
    }

    private func connection(_ server: ServerInfo) -> Connection {
        Connection(baseURL: server.url, device: device, token: nil, session: session)
    }

    private func account(_ result: AuthenticationResultDTO, server: ServerInfo) -> Account {
        Account(
            kind: .jellyfin, server: result.ServerId.map(ServerID.init(rawValue:)) ?? server.id, serverName: server.name,
            baseURL: server.url, user: UserID(rawValue: result.User.Id), userName: result.User.Name, token: result.AccessToken
        )
    }

    /// The URLs a typed address could mean, most likely first.
    static func candidates(for text: String) -> [URL] {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        let hasScheme = trimmed.contains("://")
        guard let parsed = URLComponents(string: hasScheme ? trimmed : "http://" + trimmed),
              let scheme = parsed.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parsed.host, !host.isEmpty
        else { return [] }

        func url(_ scheme: String, _ port: Int?) -> URL? {
            var c = parsed
            c.scheme = scheme; c.port = port; c.query = nil; c.fragment = nil
            return c.url
        }
        if let port = parsed.port { return [url(scheme, port)].compactMap { $0 } }
        let tries: [(String, Int?)] = switch (hasScheme, scheme) {
        case (false, _): [("http", 8096), ("https", nil)]
        case (true, "https"): [("https", nil), ("https", 8920)]
        default: [("http", 8096), ("http", nil)]
        }
        return tries.compactMap { url($0, $1) }
    }
}
