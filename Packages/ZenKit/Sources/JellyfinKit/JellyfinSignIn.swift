import Foundation
import ZenCore

/// Where Quick Connect stands. The stream that carries it ends after `.authenticated`.
public enum QuickConnectState: Hashable, Sendable {
    /// Show `code`; the user approves it in another signed-in Jellyfin app. A new code
    /// replaces an expired one, so the screen shows whichever code came last.
    case waiting(code: String)
    case authenticated(Account)
}

/// Finding a Jellyfin server and getting an `Account` from it. Separate from `MediaServer`,
/// which starts once an account exists.
public struct JellyfinSignIn: Sendable {
    let core: SignInCore
    public var device: JellyfinDevice { core.device }

    public init(device: JellyfinDevice, session: URLSession = .shared) {
        core = SignInCore(dialect: .jellyfin, device: device, session: session)
    }

    /// Broadcasts `who is JellyfinServer?` on UDP 7359 and reports each server once as it answers.
    public static func discover(timeout: Duration = .seconds(2)) -> AsyncStream<DiscoveryEvent> {
        SignInCore.discover(.jellyfin, timeout: timeout)
    }

    /// Checks a hand-typed address: `host` or `host:port`, with or without a scheme and a
    /// path. Without a port it tries Jellyfin's usual ports and the scheme's default.
    public func checkAddress(_ text: String) async throws -> ServerInfo { try await core.checkAddress(text) }

    public func signIn(to server: ServerInfo, username: String, password: String) async throws -> Account {
        try await core.signIn(to: server, username: username, password: password)
    }

    /// Initiate, show the code, poll until another device approves it, then exchange the
    /// secret for an account. Cancel by dropping the stream.
    public func quickConnect(to server: ServerInfo, pollEvery interval: Duration = .seconds(3)) -> AsyncThrowingStream<QuickConnectState, Error> {
        let core = core
        let connection = core.connection(server)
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
                        continuation.yield(.authenticated(core.account(result, server: server)))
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

    /// The URLs a typed address could mean, most likely first.
    static func candidates(for text: String) -> [URL] { SignInCore.candidates(for: text) }
}

struct QuickConnectResultDTO: Decodable {
    var Authenticated: Bool
    var Secret: String
    var Code: String
}

struct QuickConnectSecretDTO: Encodable {
    var Secret: String
}
