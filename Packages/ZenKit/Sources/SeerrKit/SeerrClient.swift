import Foundation
import Synchronization

/// Per-client in-memory TTL cache for Seerr metadata that rarely changes within a session
/// (user permissions, Radarr/Sonarr servers and profiles). Each `SeerrClient` owns its own
/// instance so tests stay completely isolated.
private final class RequestFlowCache: Sendable {
    private struct Entry<T: Sendable>: Sendable {
        var value: T
        var expires: ContinuousClock.Instant
    }

    private struct State: Sendable {
        var user: Entry<SeerrUser>?
        var servers: [MediaType: Entry<[RequestServer]>] = [:]
        var options: [String: Entry<RequestServerOptions>] = [:]
    }

    private let state = Mutex(State())

    func user() -> SeerrUser? {
        let now = ContinuousClock.now
        return state.withLock { s in
            guard let entry = s.user, now < entry.expires else { return nil }
            return entry.value
        }
    }

    func setUser(_ user: SeerrUser) {
        let expires = ContinuousClock.now + .seconds(60)
        state.withLock { $0.user = Entry(value: user, expires: expires) }
    }

    func servers(for type: MediaType) -> [RequestServer]? {
        let now = ContinuousClock.now
        return state.withLock { s in
            guard let entry = s.servers[type], now < entry.expires else { return nil }
            return entry.value
        }
    }

    func setServers(_ servers: [RequestServer], for type: MediaType) {
        let expires = ContinuousClock.now + .seconds(120)
        state.withLock { $0.servers[type] = Entry(value: servers, expires: expires) }
    }

    func serverOptions(for type: MediaType, id: Int) -> RequestServerOptions? {
        let key = "\(type.rawValue)-\(id)"
        let now = ContinuousClock.now
        return state.withLock { s in
            guard let entry = s.options[key], now < entry.expires else { return nil }
            return entry.value
        }
    }

    func setServerOptions(_ options: RequestServerOptions, for type: MediaType, id: Int) {
        let key = "\(type.rawValue)-\(id)"
        let expires = ContinuousClock.now + .seconds(120)
        state.withLock { $0.options[key] = Entry(value: options, expires: expires) }
    }
}

/// A signed-in Seerr: TMDB discover rows, search, details and requests. Seerr calls TMDB
/// with its own key, so the app needs none. A call throws `SeerrError.signedOut` once
/// the session ends.
public struct SeerrClient: Sendable {
    public let session: SeerrSession
    let connection: Connection
    private let cache = RequestFlowCache()

    public init(session: SeerrSession, urlSession: URLSession? = nil) {
        self.session = session
        connection = Connection(baseURL: session.baseURL, cookie: session.cookie, session: urlSession ?? Connection.defaultSession)
    }

    /// The signed-in user; doubles as the check that the stored session still works.
    public func currentUser() async throws -> SeerrUser {
        let user: UserDTO = try await connection.get("/auth/me")
        return user.user
    }

    /// One page of a discover row. Pages start at 1; `Page.nextPage` is the one to ask for next.
    public func discover(_ row: DiscoverRow, page: Int = 1) async throws -> Page<DiscoverTitle> {
        var query = ["page": String(page)]
        let path: String
        switch row {
        case .trending(let type):
            path = "/discover/trending"
            query["mediaType"] = type?.rawValue
        case .popular(let type):
            path = Self.discoverPath(type)
        case .upcomingMovies:
            path = "/discover/movies/upcoming"
        case .popularOn(let type, let provider, let region):
            path = Self.discoverPath(type)
            query["watchProviders"] = String(provider.id)
            query["watchRegion"] = region
        }
        let result: PageDTO = try await connection.get(path, query)
        return result.titles
    }

    /// TMDB's discover lists, most popular first.
    private static func discoverPath(_ type: MediaType) -> String {
        type == .movie ? "/discover/movies" : "/discover/tv"
    }

    /// TMDB movies and shows matching `query`. People and collections are left out.
    public func search(_ query: String, page: Int = 1) async throws -> Page<DiscoverTitle> {
        let result: PageDTO = try await connection.get("/search", ["query": query, "page": String(page)])
        return result.titles
    }

    public func details(_ mediaType: MediaType, tmdbID: Int) async throws -> TitleDetails {
        let result: TitleDTO = try await connection.get("/\(mediaType.rawValue)/\(tmdbID)")
        return result.details(as: mediaType)
    }

    /// Rotten Tomatoes' scores, and IMDb's for a movie. Seerr answers 404, thrown as
    /// `.http(status: 404)`, when no source knows the title.
    public func ratings(_ mediaType: MediaType, tmdbID: Int) async throws -> TitleRatings {
        switch mediaType {
        case .movie:
            let result: RatingsDTO = try await connection.get("/movie/\(tmdbID)/ratingscombined")
            return result.ratings
        case .tv:
            let result: RatingsDTO.RottenTomatoes = try await connection.get("/tv/\(tmdbID)/ratings")
            return result.ratings
        }
    }

    /// A show's episodes in one season, in order.
    public func episodes(tmdbID: Int, season: Int) async throws -> [EpisodeInfo] {
        let result: SeasonDetailsDTO = try await connection.get("/tv/\(tmdbID)/season/\(season)")
        return result.episodes.map(\.episode)
    }

    /// The Radarr (movies) or Sonarr (shows) servers Seerr sends requests to, with its defaults for each.
    public func servers(for type: MediaType) async throws -> [RequestServer] {
        let result: [ServerDTO] = try await connection.get("/service/\(Self.service(type))")
        return result.map(\.server)
    }

    /// One server's quality profiles and root folders, which Seerr asks the server for.
    public func serverOptions(for type: MediaType, server id: Int) async throws -> RequestServerOptions {
        let result: ServerOptionsDTO = try await connection.get("/service/\(Self.service(type))/\(id)")
        return result.options
    }

    private static func service(_ type: MediaType) -> String {
        type == .movie ? "radarr" : "sonarr"
    }

    /// The request sheet for `title`: the user's permissions and, when they may choose, every
    /// server's options. Fetches user and servers concurrently and caches them per session.
    public func requestFlow(for title: TitleDetails) async throws -> RequestFlow {
        let type = title.summary.mediaType
        let cachedUser = cache.user()
        let cachedServers = cache.servers(for: type)

        let user: SeerrUser
        let allServers: [RequestServer]?
        if let cachedUser {
            user = cachedUser
            allServers = cachedServers
        } else if cachedServers == nil {
            // Overlap `/auth/me` and `/service/radarr|sonarr` instead of waiting sequentially.
            async let userFetch = currentUser()
            async let serversFetch = try? servers(for: type)
            user = try await userFetch
            cache.setUser(user)
            if let fetched = await serversFetch {
                cache.setServers(fetched, for: type)
                allServers = fetched
            } else {
                allServers = nil
            }
        } else {
            user = try await currentUser()
            cache.setUser(user)
            allServers = cachedServers
        }

        var options: [RequestServerOptions] = []
        if user.permissions.canChooseRequestOptions {
            let resolvedServers: [RequestServer]
            if let allServers {
                resolvedServers = allServers
            } else if let fetched = try? await servers(for: type) {
                cache.setServers(fetched, for: type)
                resolvedServers = fetched
            } else {
                resolvedServers = []
            }
            let servers = resolvedServers.filter { !$0.is4K }
            let found = await withTaskGroup(of: RequestServerOptions?.self) { group in
                for server in servers {
                    group.addTask {
                        if let cached = cache.serverOptions(for: type, id: server.id) { return cached }
                        guard let fetched = try? await serverOptions(for: type, server: server.id) else { return nil }
                        cache.setServerOptions(fetched, for: type, id: server.id)
                        return fetched
                    }
                }
                return await group.reduce(into: [Int: RequestServerOptions]()) { found, options in
                    if let options { found[options.server.id] = options }
                }
            }
            options = servers.compactMap { found[$0.id] }
        }
        return RequestFlow(title: title, permissions: user.permissions, servers: options)
    }

    /// Sends a request. Returns `.approved` when the user may auto-approve, `.pending` otherwise.
    /// Seerr drops seasons already requested or available, and throws `.alreadyRequested` when
    /// none are left. A 403 is the request route's own refusal (quota, permission, blocklist);
    /// an ended session also answers 403, which `currentUser()` tells apart.
    public func request(_ draft: RequestDraft) async throws -> RequestStatus {
        let errors: [Int: SeerrError] = [401: .signedOut, 403: .requestRefused, 409: .alreadyRequested]
        let (data, response) = try await connection.send("POST", "/request", body: RequestBodyDTO(draft), errors: errors)
        // 202: every season asked for was already requested or available.
        guard response.statusCode == 201 else { throw SeerrError.alreadyRequested }
        return RequestStatus(try JSONDecoder().decode(RequestDTO.self, from: data).status)
    }
}
