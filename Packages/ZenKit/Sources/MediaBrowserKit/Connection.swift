import Foundation
import ZenCore

/// Who is calling. The server ties each token to `id`, and signing in again with the
/// same id ends that device's earlier session, so the app generates `id` once and stores it.
public struct ClientDevice: Hashable, Codable, Sendable {
    public var name: String
    public var id: String
    public var appVersion: String
    public init(name: String, id: String, appVersion: String) {
        self.name = name; self.id = id; self.appVersion = appVersion
    }
}

public enum MediaBrowserError: Error, Hashable, Sendable {
    /// The text typed as a server address is not a usable URL.
    case invalidAddress(String)
    /// Something answered at the address, but not the kind of server asked for.
    case wrongServer(URL)
    /// The token is missing, invalid or revoked: send the user back to sign-in.
    case unauthorized
    case http(status: Int)
    /// Jellyfin only; Emby has no Quick Connect.
    case quickConnectDisabled
    /// PlaybackInfo offered no direct-play source; carries the server's error code.
    case noDirectPlaySource(String?)
    /// `children(of:)` was asked for an item that is not a series or season.
    case noChildren(ItemID)
}

/// One server address plus the credentials every request carries.
package struct Connection: Sendable {
    /// Dedicated session for server API calls: disables URLCache and keeps 10 connections per host
    /// so background syncs don't starve interactive details/playback requests or other kits.
    public static let defaultSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 10
        config.timeoutIntervalForRequest = 60
        return URLSession(configuration: config)
    }()

    package var dialect: Dialect
    package var baseURL: URL {
        didSet { normalizedBaseURL = Self.normalizeBase(baseURL) }
    }
    package var device: ClientDevice {
        didSet { cachedAuthorization = Self.makeAuthorization(device: device, token: token) }
    }
    package var token: String? {
        didSet { cachedAuthorization = Self.makeAuthorization(device: device, token: token) }
    }
    package var session: URLSession
    package var timeout: TimeInterval = 60
    package private(set) var normalizedBaseURL: String
    private var cachedAuthorization: String

    package init(dialect: Dialect, baseURL: URL, device: ClientDevice, token: String?, session: URLSession) {
        self.dialect = dialect; self.baseURL = baseURL; self.device = device; self.token = token; self.session = session
        self.normalizedBaseURL = Self.normalizeBase(baseURL)
        self.cachedAuthorization = Self.makeAuthorization(device: device, token: token)
    }

    private static func normalizeBase(_ url: URL) -> String {
        var s = url.absoluteString
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// The `Authorization` header, which both servers read. Jellyfin 12 ignores the legacy `X-Emby-*` forms.
    package var authorization: String { cachedAuthorization }

    private static func makeAuthorization(device: ClientDevice, token: String?) -> String {
        var fields = [("Client", "Zen Media"), ("Device", device.name), ("DeviceId", device.id), ("Version", device.appVersion)]
        if let token { fields.append(("Token", token)) }
        return "MediaBrowser " + fields.map { "\($0)=\"\(Self.headerEscape($1))\"" }.joined(separator: ", ")
    }

    /// The server URL-decodes each value, so anything beyond plain ASCII words is percent-encoded.
    private static let headerSafe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 -._~()")
    static func headerEscape(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: headerSafe) ?? value
    }

    package func url(_ path: String, _ query: [String: String] = [:]) -> URL {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return components.url!
    }

    /// A URL handed to the player or another process, which cannot send headers.
    package func keyedURL(_ path: String, _ query: [String: String] = [:]) -> URL {
        var query = query
        query[dialect.tokenQueryKey] = token
        return url(path, query)
    }

    @discardableResult
    package func send(_ method: String, _ path: String, _ query: [String: String] = [:], body: (any Encodable)? = nil) async throws -> Data {
        var request = URLRequest(url: url(path, query))
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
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
        case 401: throw MediaBrowserError.unauthorized
        default: throw MediaBrowserError.http(status: status)
        }
    }

    package func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try Wire.decode(T.self, from: await send("GET", path, query))
    }

    package func post<T: Decodable>(_ path: String, _ query: [String: String] = [:], body: (any Encodable)? = nil) async throws -> T {
        try Wire.decode(T.self, from: await send("POST", path, query, body: body))
    }
}

package enum Wire {
    package static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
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

    /// Both servers send up to seven fractional digits, which the ISO 8601 parsers reject.
    /// Fast zero-allocation ASCII parser for `YYYY-MM-DDTHH:MM:SS(.frac)?(Z|±HH:?MM)` with
    /// fallback for unusual forms.
    package static func parseDate(_ text: String) -> Date? {
        if let parsed = parseFastISO8601(text) { return parsed }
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

    private static func parseFastISO8601(_ text: String) -> Date? {
        var s = text
        return s.withUTF8 { buf -> Date? in
            let n = buf.count
            // Minimum length: "YYYY-MM-DDTHH:MM:SSZ" = 20 bytes
            guard n >= 19 else { return nil }
            @inline(__always) func digit(_ i: Int) -> Int? {
                let c = buf[i]
                guard c >= 48 && c <= 57 else { return nil }
                return Int(c - 48)
            }
            @inline(__always) func two(_ i: Int) -> Int? {
                guard let a = digit(i), let b = digit(i + 1) else { return nil }
                return a * 10 + b
            }
            @inline(__always) func four(_ i: Int) -> Int? {
                guard let a = two(i), let b = two(i + 2) else { return nil }
                return a * 100 + b
            }

            guard buf[4] == 45, buf[7] == 45, (buf[10] == 84 || buf[10] == 116 || buf[10] == 32),
                  buf[13] == 58, buf[16] == 58,
                  let year = four(0), let month = two(5), let day = two(8),
                  let hour = two(11), let minute = two(14), let second = two(17),
                  month >= 1 && month <= 12, day >= 1 && day <= 31,
                  hour <= 23, minute <= 59, second <= 60
            else { return nil }

            var idx = 19
            var millis = 0
            if idx < n && buf[idx] == 46 { // '.'
                idx += 1
                var scale = 100
                var digitsRead = 0
                while idx < n, let d = digit(idx) {
                    if scale > 0 {
                        millis += d * scale
                        scale /= 10
                    }
                    digitsRead += 1
                    idx += 1
                }
                guard digitsRead > 0 else { return nil }
            }

            var tzOffsetSeconds = 0
            if idx < n {
                let tz = buf[idx]
                if tz == 90 || tz == 122 { // 'Z' or 'z'
                    idx += 1
                } else if tz == 43 || tz == 45 { // '+' or '-'
                    let sign = tz == 43 ? 1 : -1
                    idx += 1
                    guard idx + 2 <= n, let tzH = two(idx) else { return nil }
                    idx += 2
                    if idx < n && buf[idx] == 58 { idx += 1 }
                    guard idx + 2 <= n, let tzM = two(idx) else { return nil }
                    idx += 2
                    tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
                } else {
                    return nil
                }
            }
            guard idx == n else { return nil }

            // Howard Hinnant's civil-from-days algorithm (days since 1970-01-01).
            let y = year - (month <= 2 ? 1 : 0)
            let era = (y >= 0 ? y : y - 399) / 400
            let yoe = y - era * 400
            let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
            let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
            let days = Int64(era) * 146097 + Int64(doe) - 719468
            let wholeSeconds = days * 86400 + Int64(hour * 3600 + minute * 60 + second - tzOffsetSeconds)
            return Date(timeIntervalSince1970: Double(wholeSeconds) + Double(millis) / 1000.0)
        }
    }

    static let ticksPerSecond: Double = 10_000_000
    package static func seconds(_ ticks: Int64) -> TimeInterval { Double(ticks) / ticksPerSecond }
    package static func ticks(_ seconds: TimeInterval) -> Int64 { Int64((seconds * ticksPerSecond).rounded()) }
}
