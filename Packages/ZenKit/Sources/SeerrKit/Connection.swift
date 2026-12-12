import Foundation

/// One Seerr address plus the session cookie every signed-in request carries. Cookies
/// are sent by hand rather than through `HTTPCookieStorage`, so `SeerrSession` stays
/// the only place a session lives.
struct Connection: Sendable {
    /// Dedicated session for Seerr calls (no URLCache, separate connection pool from Jellyfin/Emby).
    static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 8
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    static let cookieName = "connect.sid"

    var baseURL: URL
    var cookie: String?
    var session: URLSession
    var timeout: TimeInterval = 15

    /// How a non-2xx status reads for most routes. Seerr answers 401 with no cookie and
    /// 403 with an expired one.
    static let signedInErrors: [Int: SeerrError] = [401: .signedOut, 403: .signedOut]

    /// Seerr's web client encodes queries with only RFC 3986 unreserved characters left bare;
    /// `URLQueryItem` would leave `+ ( ) ! * '` alone, which breaks search for titles holding them.
    private static let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var components = URLComponents(url: baseURL.appending(path: "api/v1" + path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.percentEncodedQueryItems = query.sorted { $0.key < $1.key }.map {
                URLQueryItem(name: $0.key, value: $0.value.addingPercentEncoding(withAllowedCharacters: Self.unreserved))
            }
        }
        return components.url!
    }

    /// Sends one request and returns the body and the 2xx status. Any other status
    /// throws the error `errors` maps it to, or `.http(status:)`.
    @discardableResult
    func send(
        _ method: String, _ path: String, _ query: [String: String] = [:], body: (any Encodable)? = nil,
        errors: [Int: SeerrError] = signedInErrors
    ) async throws -> (data: Data, response: HTTPURLResponse) {
        var request = URLRequest(url: url(path, query))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let cookie { request.setValue("\(Self.cookieName)=\(cookie)", forHTTPHeaderField: "Cookie") }
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        let http = response as! HTTPURLResponse
        guard (200..<300).contains(http.statusCode) else {
            throw errors[http.statusCode] ?? SeerrError.http(status: http.statusCode)
        }
        return (data, http)
    }

    func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try JSONDecoder().decode(T.self, from: await send("GET", path, query).data)
    }

    /// Signs in through `path` and returns the session Seerr's `Set-Cookie` started.
    func signIn(_ path: String, body: any Encodable) async throws -> SeerrSession {
        let errors: [Int: SeerrError] = [401: .invalidCredentials, 403: .invalidCredentials]
        let response = try await send("POST", path, body: body, errors: errors).response
        guard let fields = response.allHeaderFields as? [String: String],
              let cookie = HTTPCookie.cookies(withResponseHeaderFields: fields, for: response.url ?? baseURL)
                  .first(where: { $0.name == Self.cookieName })
        else { throw SeerrError.invalidCredentials }
        return SeerrSession(baseURL: baseURL, cookie: cookie.value)
    }
}
