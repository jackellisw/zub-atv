import Foundation
import ZenCore

/// A server that answered `/System/Info/Public`, ready to sign in to.
public struct ServerInfo: Hashable, Codable, Sendable {
    public var id: ServerID
    public var name: String
    public var version: String?
    public var url: URL
    public init(id: ServerID, name: String, version: String?, url: URL) {
        self.id = id; self.name = name; self.version = version; self.url = url
    }
}

/// Finding a server and getting an `Account` from it, the same way on both servers.
/// Separate from `MediaServer`, which starts once an account exists.
package struct SignInCore: Sendable {
    package let dialect: Dialect
    package let device: ClientDevice
    let session: URLSession

    package init(dialect: Dialect, device: ClientDevice, session: URLSession) {
        self.dialect = dialect; self.device = device; self.session = session
    }

    /// Checks a hand-typed address: `host` or `host:port`, with or without a scheme and a
    /// path. Without a port it tries the usual ports (both servers share them) and the scheme's default.
    package func checkAddress(_ text: String) async throws -> ServerInfo {
        let candidates = Self.candidates(for: text)
        guard !candidates.isEmpty else { throw MediaBrowserError.invalidAddress(text) }
        var firstError: Error?
        for url in candidates {
            do { return try await serverInfo(at: url) } catch { firstError = firstError ?? error }
        }
        throw firstError!
    }

    package func signIn(to server: ServerInfo, username: String, password: String) async throws -> Account {
        let result: AuthenticationResultDTO = try await connection(server).post(
            "/Users/AuthenticateByName", body: AuthenticateByNameDTO(Username: username, Pw: password)
        )
        return account(result, server: server)
    }

    func serverInfo(at url: URL) async throws -> ServerInfo {
        var connection = Connection(dialect: dialect, baseURL: url, device: device, token: nil, session: session)
        connection.timeout = 5
        let data: Data
        do { data = try await connection.send("GET", "/System/Info/Public") } catch MediaBrowserError.http {
            throw MediaBrowserError.wrongServer(url)
        }
        guard let info = try? Wire.decode(PublicSystemInfoDTO.self, from: data), dialect.isProduct(info.ProductName) else {
            throw MediaBrowserError.wrongServer(url)
        }
        return ServerInfo(id: ServerID(rawValue: info.Id), name: info.ServerName ?? url.host() ?? url.absoluteString, version: info.Version, url: url)
    }

    package func connection(_ server: ServerInfo) -> Connection {
        Connection(dialect: dialect, baseURL: server.url, device: device, token: nil, session: session)
    }

    package func account(_ result: AuthenticationResultDTO, server: ServerInfo) -> Account {
        Account(
            kind: dialect.kind, server: result.ServerId.map(ServerID.init(rawValue:)) ?? server.id, serverName: server.name,
            baseURL: server.url, user: UserID(rawValue: result.User.Id), userName: result.User.Name, token: result.AccessToken
        )
    }

    /// The URLs a typed address could mean, most likely first.
    package static func candidates(for text: String) -> [URL] {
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
