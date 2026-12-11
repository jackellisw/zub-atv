import Foundation

/// The request sheet's questions, one step at a time, and the answers so far. Every answer
/// starts at Seerr's default, so going straight through requests what Seerr would have chosen.
/// Steps with nothing to ask are left out: the server, profile and folder for a user Seerr does
/// not let choose them, and any of them with a single option.
public struct RequestFlow: Hashable, Sendable, Identifiable {
    public enum Step: Hashable, Sendable {
        case seasons, server, profile, rootFolder, confirm
    }

    public let mediaType: MediaType
    public let tmdbID: Int
    /// A show's seasons, specials aside; empty for a movie.
    public let seasons: [SeasonInfo]
    /// The servers the user may send this to, 4K ones left out; empty when Seerr picks.
    public let servers: [RequestServerOptions]
    public private(set) var step: Step
    public private(set) var seasonSelection = SeasonSelection.all
    public private(set) var destination: RequestDestination?
    private let isAnime: Bool

    public var id: String { "\(mediaType.rawValue)-\(tmdbID)" }

    /// `servers` as Seerr lists them for the title's media type; they count only when
    /// `permissions` let the user choose.
    public init(title: TitleDetails, permissions: SeerrPermissions, servers: [RequestServerOptions]) {
        mediaType = title.summary.mediaType
        tmdbID = title.summary.tmdbID
        seasons = title.seasons
        isAnime = title.isAnime
        self.servers = permissions.canChooseRequestOptions
            ? servers.filter { !$0.server.is4K && !$0.profiles.isEmpty && !$0.rootFolders.isEmpty }
            : []
        step = .confirm
        if let first = self.servers.first(where: \.server.isDefault) ?? self.servers.first {
            destination = defaults(on: first)
        }
        step = steps[0]
    }

    public var steps: [Step] {
        var steps: [Step] = []
        if mediaType == .tv { steps.append(.seasons) }
        if servers.count > 1 { steps.append(.server) }
        if let server, server.profiles.count > 1 { steps.append(.profile) }
        if let server, server.rootFolders.count > 1 { steps.append(.rootFolder) }
        steps.append(.confirm)
        return steps
    }

    /// Nothing to ask, so the request can go without the sheet.
    public var asksNothing: Bool { steps == [.confirm] }

    /// The chosen server and its options.
    public var server: RequestServerOptions? {
        destination.flatMap { destination in servers.first { $0.server.id == destination.server } }
    }

    /// Where Seerr would send the request on the chosen server, had the user not chosen.
    public var seerrDefault: RequestDestination? { server.map(defaults(on:)) }

    public var draft: RequestDraft {
        let media: RequestMedia = mediaType == .movie ? .movie(tmdbID: tmdbID) : .show(tmdbID: tmdbID, seasons: seasonSelection)
        return RequestDraft(media: media, destination: destination)
    }

    // MARK: Moving

    /// False while the seasons step has none chosen.
    public var canAdvance: Bool {
        step != .confirm && !(step == .seasons && seasonSelection == .some([]))
    }

    public mutating func advance() {
        guard canAdvance, let index = steps.firstIndex(of: step) else { return }
        step = steps[index + 1]
    }

    /// Steps back, or returns false on the first step, where back closes the sheet.
    public mutating func goBack() -> Bool {
        guard let index = steps.firstIndex(of: step), index > 0 else { return false }
        step = steps[index - 1]
        return true
    }

    // MARK: Answering

    public mutating func chooseAllSeasons() {
        seasonSelection = .all
    }

    /// From All, picks just `number`; otherwise adds or removes it. Only seasons that can
    /// still be requested count.
    public mutating func toggleSeason(_ number: Int) {
        guard seasons.contains(where: { $0.number == number && $0.availability.canRequest }) else { return }
        switch seasonSelection {
        case .all:
            seasonSelection = .some([number])
        case .some(var chosen):
            if chosen.remove(number) == nil { chosen.insert(number) }
            seasonSelection = .some(chosen)
        }
    }

    /// Picks a server with its own defaults, which may change the steps after this one.
    public mutating func chooseServer(_ id: Int) {
        guard let options = servers.first(where: { $0.server.id == id }) else { return }
        destination = defaults(on: options)
        advance()
    }

    public mutating func chooseProfile(_ id: Int) {
        guard server?.profiles.contains(where: { $0.id == id }) == true else { return }
        destination?.profile = id
        advance()
    }

    public mutating func chooseRootFolder(_ path: String) {
        guard server?.rootFolders.contains(where: { $0.path == path }) == true else { return }
        destination?.rootFolder = path
        advance()
    }

    /// Seerr's profile and folder on `server`, anime's for an anime show when the server has
    /// them, falling back to the first the server lists when Seerr's default is gone.
    private func defaults(on server: RequestServerOptions) -> RequestDestination {
        let preferred = (mediaType == .tv && isAnime ? server.server.animeDefaults : nil) ?? server.server.defaults
        let profile = server.profiles.contains { $0.id == preferred.profile } ? preferred.profile : server.profiles[0].id
        let folder = server.rootFolders.contains { $0.path == preferred.rootFolder } ? preferred.rootFolder : server.rootFolders[0].path
        return RequestDestination(server: server.server.id, profile: profile, rootFolder: folder)
    }
}
