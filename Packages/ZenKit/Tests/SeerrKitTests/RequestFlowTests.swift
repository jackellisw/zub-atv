import Foundation
import Testing
@testable import SeerrKit

// The request sheet's steps, against the recorded Breaking Bad and Big Buck Bunny and the fake
// Radarr and Sonarr that seerr-up.sh registers.

private let requester = SeerrPermissions(rawValue: 32)
private let advanced = requester.union(.requestAdvanced)

private func sonarr() throws -> RequestServerOptions { try fixture("service_sonarr_0", as: ServerOptionsDTO.self).options }
private func radarr() throws -> RequestServerOptions { try fixture("service_radarr_0", as: ServerOptionsDTO.self).options }

@Test func aRequesterWithoutChoicesSendsAMovieAtOnce() throws {
    let flow = RequestFlow(title: try details("movie_unrequested", .movie), permissions: requester, servers: [try radarr()])
    #expect(flow.asksNothing)
    #expect(flow.draft == RequestDraft(media: .movie(tmdbID: 10378)))
}

@Test func aRequesterWithoutChoicesPicksSeasonsOnly() throws {
    let flow = RequestFlow(title: try details("tv_unrequested", .tv), permissions: requester, servers: [try sonarr()])
    #expect(flow.steps == [.seasons, .confirm])
    #expect(flow.step == .seasons)
    #expect(flow.draft == RequestDraft(media: .show(tmdbID: 1396, seasons: .all)))
}

@Test func anAdvancedRequestAsksSeasonsThenProfileThenFolder() throws {
    var flow = RequestFlow(title: try details("tv_unrequested", .tv), permissions: advanced, servers: [try sonarr()])
    #expect(flow.steps == [.seasons, .profile, .rootFolder, .confirm])
    // Every answer starts at Seerr's default.
    #expect(flow.draft == RequestDraft(media: .show(tmdbID: 1396, seasons: .all), destination: .init(server: 0, profile: 6, rootFolder: "/data/tv")))

    flow.advance()
    #expect(flow.step == .profile)
    flow.chooseProfile(4)
    #expect(flow.step == .rootFolder)
    flow.chooseRootFolder("/data/anime")
    #expect(flow.step == .confirm)
    #expect(flow.draft.destination == .init(server: 0, profile: 4, rootFolder: "/data/anime"))
    #expect(!flow.canAdvance)

    let backs = (0..<4).map { _ in flow.goBack() }
    #expect(backs == [true, true, true, false], "back from the first step closes the sheet")
    #expect(flow.step == .seasons)
}

@Test func choosingSeasonsNarrowsFromAll() throws {
    var flow = RequestFlow(title: try details("tv_unrequested", .tv), permissions: requester, servers: [])
    flow.toggleSeason(2)
    #expect(flow.seasonSelection == .some([2]))
    flow.toggleSeason(4)
    flow.toggleSeason(2)
    #expect(flow.seasonSelection == .some([4]))
    flow.toggleSeason(4)
    #expect(!flow.canAdvance, "no season chosen")
    flow.advance()
    #expect(flow.step == .seasons)
    flow.chooseAllSeasons()
    flow.advance()
    #expect(flow.step == .confirm)
    #expect(flow.draft.media == .show(tmdbID: 1396, seasons: .all))
}

@Test func seasonsOnTheirWayCannotBeChosen() throws {
    // Season 1 of the recorded request is processing.
    var flow = RequestFlow(title: try details("tv_requested", .tv), permissions: requester, servers: [])
    flow.toggleSeason(1)
    #expect(flow.seasonSelection == .all)
    flow.toggleSeason(2)
    #expect(flow.seasonSelection == .some([2]))
}

@Test func animeTakesSonarrsAnimeDefaults() throws {
    var anime = try details("tv_unrequested", .tv)
    anime.isAnime = true
    let flow = RequestFlow(title: anime, permissions: advanced, servers: [try sonarr()])
    #expect(flow.draft.destination == .init(server: 0, profile: 4, rootFolder: "/data/anime"))
}

@Test func aSecondServerAddsAStepAndBringsItsOwnDefaults() throws {
    var second = try radarr()
    second.server.id = 1
    second.server.isDefault = false
    second.server.defaults = .init(profile: 5, rootFolder: "/gone")
    second.profiles = [QualityProfile(id: 5, name: "Ultra-HD")]
    var flow = RequestFlow(title: try details("movie_unrequested", .movie), permissions: advanced, servers: [try radarr(), second])
    #expect(flow.steps == [.server, .profile, .rootFolder, .confirm])
    #expect(flow.server?.server.id == 0, "Seerr's default server comes first")

    flow.chooseServer(1)
    // One profile leaves nothing to ask; a default folder the server lost falls back to its first.
    #expect(flow.steps == [.server, .rootFolder, .confirm])
    #expect(flow.step == .rootFolder)
    #expect(flow.draft.destination == .init(server: 1, profile: 5, rootFolder: "/data/movies"))
}

@Test func fourKServersAreLeftOut() throws {
    var uhd = try radarr()
    uhd.server.id = 1
    uhd.server.is4K = true
    let flow = RequestFlow(title: try details("movie_unrequested", .movie), permissions: advanced, servers: [uhd, try radarr()])
    #expect(flow.servers.map(\.server.id) == [0])
    #expect(flow.steps == [.profile, .rootFolder, .confirm])
}
