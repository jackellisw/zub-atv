import Foundation
import ZenCore

/// Who is calling. Jellyfin ties each token to `id`, and signing in again with the
/// same id ends that device's earlier session, so the app generates `id` once and stores it.
public struct JellyfinDevice: Hashable, Codable, Sendable {
    public var name: String
    public var id: String
    public var appVersion: String
    public init(name: String, id: String, appVersion: String) {
        self.name = name; self.id = id; self.appVersion = appVersion
    }
}

public enum JellyfinError: Error, Hashable, Sendable {
    /// The text typed as a server address is not a usable URL.
    case invalidAddress(String)
    /// Something answered at the address, but not a Jellyfin server.
    case notJellyfin(URL)
    /// The token is missing, invalid or revoked: send the user back to sign-in.
    case unauthorized
    case http(status: Int)
    case quickConnectDisabled
    /// PlaybackInfo offered no direct-play source; carries the server's error code.
    case noDirectPlaySource(String?)
    /// `children(of:)` was asked for an item that is not a series or season.
    case noChildren(ItemID)
}

/// One server address plus the credentials every request carries.
struct Connection: Sendable {
    var baseURL: URL
    var device: JellyfinDevice
    var token: String?
    var session: URLSession
    var timeout: TimeInterval = 60

    /// The `Authorization` header. 12.x ignores the legacy `X-Emby-*` forms.
    var authorization: String {
        var fields = [("Client", "Zen Media"), ("Device", device.name), ("DeviceId", device.id), ("Version", device.appVersion)]
        if let token { fields.append(("Token", token)) }
        return "MediaBrowser " + fields.map { "\($0)=\"\(Self.headerEscape($1))\"" }.joined(separator: ", ")
    }

    /// The server URL-decodes each value, so anything beyond plain ASCII words is percent-encoded.
    private static let headerSafe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 -._~()")
    static func headerEscape(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: headerSafe) ?? value
    }

    func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return components.url!
    }

    /// A URL handed to the player or another process, which cannot send headers.
    func keyedURL(_ path: String, _ query: [String: String] = [:]) -> URL {
        var query = query
        query["ApiKey"] = token
        return url(path, query)
    }

    @discardableResult
    func send(_ method: String, _ path: String, _ query: [String: String] = [:], body: (any Encodable)? = nil) async throws -> Data {
        var request = URLRequest(url: url(path, query))
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return data
        case 401: throw JellyfinError.unauthorized
        default: throw JellyfinError.http(status: status)
        }
    }

    func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try Wire.decode(T.self, from: await send("GET", path, query))
    }

    func post<T: Decodable>(_ path: String, _ query: [String: String] = [:], body: (any Encodable)? = nil) async throws -> T {
        try Wire.decode(T.self, from: await send("POST", path, query, body: body))
    }
}

enum Wire {
    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = parseDate(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO 8601 date: \(text)")
            }
            return date
        }
        return try decoder.decode(type, from: data)
    }

    /// Jellyfin sends up to seven fractional digits, which the ISO 8601 parsers reject,
    /// so the fraction is cut to milliseconds first.
    static func parseDate(_ text: String) -> Date? {
        var main = Substring(text)
        var zone = "Z"
        if main.hasSuffix("Z") {
            main = main.dropLast()
        } else if let range = main.range(of: #"[+-]\d\d:?\d\d$"#, options: .regularExpression) {
            zone = String(main[range]); main = main[..<range.lowerBound]
        }
        var fraction = "000"
        if let dot = main.firstIndex(of: ".") {
            fraction = String((main[main.index(after: dot)...] + "000").prefix(3))
            main = main[..<dot]
        }
        return try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse("\(main).\(fraction)\(zone)")
    }

    static let ticksPerSecond: Double = 10_000_000
    static func seconds(_ ticks: Int64) -> TimeInterval { Double(ticks) / ticksPerSecond }
    static func ticks(_ seconds: TimeInterval) -> Int64 { Int64((seconds * ticksPerSecond).rounded()) }
}
