import Foundation

/// Where Quick Connect sign-in stands. The stream that carries it ends after `.signedIn`.
public enum SeerrSignInState: Hashable, Sendable {
    /// Seerr asked Jellyfin for this code. With an approver the app is already approving
    /// it; without one, show it for the user to approve in another Jellyfin app.
    case waiting(code: String)
    case signedIn(SeerrSession)
}

/// Getting a `SeerrSession` with the user's Jellyfin account. Seerr never takes a
/// Jellyfin token from a client: it signs in to Jellyfin itself, with the password or
/// with a Quick Connect code.
public struct SeerrSignIn: Sendable {
    let connection: Connection

    public init(baseURL: URL, session: URLSession = .shared) {
        connection = Connection(baseURL: baseURL, cookie: nil, session: session)
    }

    public func signIn(username: String, password: String) async throws -> SeerrSession {
        try await connection.signIn("/auth/jellyfin", body: PasswordSignInDTO(username: username, password: password))
    }

    /// Seerr 3.4+ with Jellyfin. Pass `approve` to approve the code with the app's own
    /// Jellyfin session (`JellyfinServer.authorizeQuickConnect`), so the user types
    /// nothing. Cancel by dropping the stream.
    public func quickConnect(
        approve: (@Sendable (String) async throws -> Void)? = nil, pollEvery interval: Duration = .seconds(2)
    ) -> AsyncThrowingStream<SeerrSignInState, Error> {
        let connection = connection
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    func start() async throws -> QuickConnectDTO {
                        let request = try await Self.initiate(connection)
                        continuation.yield(.waiting(code: request.code))
                        try await approve?(request.code)
                        return request
                    }
                    var request = try await start()
                    while true {
                        let check: QuickConnectCheckDTO
                        do {
                            check = try await connection.get("/auth/jellyfin/quickconnect/check", ["secret": request.secret])
                        } catch SeerrError.http(status: 404) {
                            // Jellyfin drops a code after ten minutes; start over with a fresh one.
                            request = try await start()
                            continue
                        }
                        if check.authenticated { break }
                        try await Task.sleep(for: interval)
                    }
                    let session = try await connection.signIn(
                        "/auth/jellyfin/quickconnect/authenticate", body: SecretDTO(secret: request.secret)
                    )
                    continuation.yield(.signedIn(session))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 404 before Seerr 3.4, 403 when Seerr runs on Emby, 500 when Jellyfin's Quick Connect is off.
    private static func initiate(_ connection: Connection) async throws -> QuickConnectDTO {
        let unavailable: [Int: SeerrError] = [403: .quickConnectUnavailable, 404: .quickConnectUnavailable, 500: .quickConnectUnavailable]
        let data = try await connection.send("POST", "/auth/jellyfin/quickconnect/initiate", errors: unavailable).data
        return try JSONDecoder().decode(QuickConnectDTO.self, from: data)
    }
}
