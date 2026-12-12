import Foundation
import ZenCore

/// A server that answered `/System/Info/Public`, ready to sign in to.
public struct ServerInfo: Hashable, Codable, Sendable {
    public var id: ServerID
    public var name: String
    public var version: String?
    public var url: URL
    public var kind: ServerKind
    public init(id: ServerID, name: String, version: String?, url: URL, kind: ServerKind) {
        self.id = id; self.name = name; self.version = version; self.url = url; self.kind = kind
    }
}

/// Finding a server before knowing whether it runs Jellyfin or Emby.
public enum ServerFinder {
    /// Checks a hand-typed address and reports which server answered it in `ServerInfo.kind`.
    public static func checkAddress(_ text: String, device: ClientDevice, session: URLSession = .shared) async throws -> ServerInfo {
        try await find(text, accepting: Dialect.allCases, device: device, session: session)
    }

    /// Probes all candidate URLs concurrently (Happy Eyeballs) so a firewalled port doesn't stall
    /// fallback for 5 seconds, while still preferring earlier candidates if both answer cleanly.
    static func find(_ text: String, accepting dialects: [Dialect], device: ClientDevice, session: URLSession) async throws -> ServerInfo {
        let candidates = SignInCore.candidates(for: text)
        guard !candidates.isEmpty else { throw MediaBrowserError.invalidAddress(text) }
        if candidates.count == 1 {
            return try await serverInfo(at: candidates[0], accepting: dialects, device: device, session: session)
        }
        let result: Result<ServerInfo, Error> = await withTaskGroup(of: (Int, Result<ServerInfo, Error>).self) { group in
            for (index, url) in candidates.enumerated() {
                group.addTask {
                    do {
                        return (index, .success(try await serverInfo(at: url, accepting: dialects, device: device, session: session)))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            var errors: [Int: Error] = [:]
            var winner: (index: Int, info: ServerInfo)?
            while let (index, outcome) = await group.next() {
                switch outcome {
                case .success(let info):
                    if index == 0 || (0..<index).allSatisfy({ errors[$0] != nil }) {
                        group.cancelAll()
                        return .success(info)
                    }
                    if winner == nil || index < winner!.index {
                        winner = (index, info)
                    }
                    group.cancelAll()
                    return .success(winner!.info)
                case .failure(let error):
                    errors[index] = error
                }
            }
            if let winner { return .success(winner.info) }
            return .failure(errors[0] ?? errors.values.first!)
        }
        return try result.get()
    }

    static func serverInfo(at url: URL, accepting dialects: [Dialect], device: ClientDevice, session: URLSession) async throws -> ServerInfo {
        // The public route reads no token, so either dialect asks the same way.
        var connection = Connection(dialect: dialects[0], baseURL: url, device: device, token: nil, session: session)
        connection.timeout = 5
        let data: Data
        do { data = try await connection.send("GET", "/System/Info/Public") } catch MediaBrowserError.http {
            throw MediaBrowserError.wrongServer(url)
        }
        guard let info = try? Wire.decode(PublicSystemInfoDTO.self, from: data),
              let dialect = Dialect(product: info.ProductName), dialects.contains(dialect)
        else { throw MediaBrowserError.wrongServer(url) }
        return ServerInfo(
            id: ServerID(rawValue: info.Id), name: info.ServerName ?? url.host() ?? url.absoluteString,
            version: info.Version, url: url, kind: dialect.kind
        )
    }
}

/// Getting an `Account` from a server of one kind, the same way on both servers.
/// Separate from `MediaServer`, which starts once an account exists.
package struct SignInCore: Sendable {
    package let dialect: Dialect
    package let device: ClientDevice
    let session: URLSession

    package init(dialect: Dialect, device: ClientDevice, session: URLSession) {
        self.dialect = dialect; self.device = device; self.session = session
    }

    /// Checks a hand-typed address: `host` or `host:port`, with or without a scheme and a
    /// path. Without a port it tries the usual ports (both servers share them) and the scheme's
    /// default. A server of the other kind counts as `wrongServer`.
    package func checkAddress(_ text: String) async throws -> ServerInfo {
        try await ServerFinder.find(text, accepting: [dialect], device: device, session: session)
    }

    package func signIn(to server: ServerInfo, username: String, password: String) async throws -> Account {
        let result: AuthenticationResultDTO = try await connection(server).post(
            "/Users/AuthenticateByName", body: AuthenticateByNameDTO(Username: username, Pw: password)
        )
        return account(result, server: server)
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
