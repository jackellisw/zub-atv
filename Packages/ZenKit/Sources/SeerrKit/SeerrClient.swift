import Foundation

/// A signed-in Seerr: TMDB discover rows, search, details and requests. Seerr calls TMDB
/// with its own key, so the app needs none. A call throws `SeerrError.signedOut` once
/// the session ends.
public struct SeerrClient: Sendable {
    public let session: SeerrSession
    let connection: Connection

    public init(session: SeerrSession, urlSession: URLSession = .shared) {
        self.session = session
        connection = Connection(baseURL: session.baseURL, cookie: session.cookie, session: urlSession)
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
            return TitleRatings(critics: result.rt?.criticsScore, audience: result.rt?.audienceScore, imdb: result.imdb?.criticsScore)
        case .tv:
            let result: RatingsDTO.RottenTomatoes = try await connection.get("/tv/\(tmdbID)/ratings")
            return TitleRatings(critics: result.criticsScore, audience: result.audienceScore)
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
    /// server's options. A server Seerr cannot reach is left out; with none left, Seerr's
    /// defaults apply.
    public func requestFlow(for title: TitleDetails) async throws -> RequestFlow {
        let user = try await currentUser()
        let type = title.summary.mediaType
        var options: [RequestServerOptions] = []
        if user.permissions.canChooseRequestOptions {
            let servers = ((try? await servers(for: type)) ?? []).filter { !$0.is4K }
            let found = await withTaskGroup(of: RequestServerOptions?.self) { group in
                for server in servers {
                    group.addTask { try? await serverOptions(for: type, server: server.id) }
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
