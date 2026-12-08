import Foundation
import Testing
@testable import AddonKit

private let matrix = ContentID.movie(imdb: "tt0133093")
private let episode = ContentID.episode(imdb: "tt0898266", season: 9, episode: 17)

private func client(timeout: Duration = .seconds(5)) -> AddonClient {
    AddonClient(session: StubProtocol.session, timeout: timeout)
}

// MARK: - Install

@Test func installFromDeepLinkFetchesTheHTTPSManifest() async throws {
    try StubProtocol.route("https://install-ok.test/torbox=KEY%7Csort=size/manifest.json", fixture: "manifest_torrentio_torbox")
    let addon = try await client().install(link: "stremio://install-ok.test/torbox=KEY|sort=size")
    #expect(addon.name == "Torrentio TB")
    #expect(addon.manifestURL.absoluteString == "https://install-ok.test/torbox=KEY%7Csort=size/manifest.json")
    #expect(StubProtocol.requests(to: "install-ok.test") == ["https://install-ok.test/torbox=KEY%7Csort=size/manifest.json"])
}

@Test func installRejectsAddonsThatCannotPlayAnything() async throws {
    try StubProtocol.route("https://install-meta.test/manifest.json", fixture: "manifest_cinemeta")
    await #expect(throws: AddonError.noStreams(addonName: "Cinemeta")) {
        try await client().install(link: "https://install-meta.test/manifest.json")
    }
}

@Test func installRejectsUnconfiguredAddons() async throws {
    try StubProtocol.route("https://install-config.test/manifest.json", fixture: "manifest_configuration_required")
    await #expect(throws: AddonError.needsConfiguration(addonName: "Debrid Search")) {
        try await client().install(link: "https://install-config.test")
    }
}

@Test func installReportsWhatWentWrong() async throws {
    StubProtocol.route("https://install-html.test/manifest.json", .init(body: Data("<html>hi</html>".utf8)))
    StubProtocol.route("https://install-down.test/manifest.json", .init(fails: true))
    await #expect(throws: AddonError.invalidLink) { try await client().install(link: "magnet:?xt=urn:btih:abc") }
    await #expect(throws: AddonError.notAnAddon) { try await client().install(link: "install-html.test") }
    await #expect(throws: AddonError.http(status: 404)) { try await client().install(link: "install-missing.test") }
    await #expect(throws: AddonError.unreachable) { try await client().install(link: "install-down.test") }
}

@Test func errorsReadAsPlainWords() {
    let errors: [AddonError] = [.invalidLink, .unreachable, .http(status: 500), .notAnAddon, .noStreams(addonName: "X"), .needsConfiguration(addonName: "X")]
    for error in errors {
        let text = error.localizedDescription
        #expect(!text.isEmpty && !text.contains("AddonKit") && !text.contains("error 0"))
    }
}

// MARK: - Streams

@Test func streamsComeInInstallOrderWhateverFinishesFirst() async throws {
    let slow = try addon("manifest_torrentio_torbox", at: "https://order-slow.test/cfg")
    let fast = try addon("manifest_bettermetadata", at: "https://order-fast.test")
    // The first addon answers last; its streams still come first.
    try StubProtocol.route("https://order-slow.test/cfg/stream/movie/tt0133093.json", fixture: "streams_torrentio_torbox", delay: 0.3)
    try StubProtocol.route("https://order-fast.test/stream/movie/tt0133093.json", fixture: "streams_mediafusion_proxy")
    let streams = await client().streams(for: matrix, from: [slow, fast])
    #expect(streams.map(\.addonName) == Array(repeating: "Torrentio TB", count: 3) + Array(repeating: "Better Metadata", count: 2))
    #expect(streams.first?.name == "[TB+] Torrentio\n4k DV | HDR")
}

@Test func movingAnAddonUpPutsItsStreamsFirst() async throws {
    let first = try addon("manifest_torrentio_torbox", at: "https://move-a.test/cfg")
    let second = try addon("manifest_bettermetadata", at: "https://move-b.test")
    try StubProtocol.route("https://move-a.test/cfg/stream/movie/tt0133093.json", fixture: "streams_torrentio_torbox")
    try StubProtocol.route("https://move-b.test/stream/movie/tt0133093.json", fixture: "streams_mediafusion_proxy")
    var addons = [first, second]

    addons.move(second.id, by: -1)
    #expect(await client().streams(for: matrix, from: addons).map(\.addonName).first == "Better Metadata")
    addons.move(second.id, by: -5)
    #expect(addons == [second, first])
    addons.move(second.id, by: 5)
    #expect(addons == [first, second])
    #expect(await client().streams(for: matrix, from: addons).map(\.addonName).first == "Torrentio TB")
}

@Test func onlyAddonsThatServeTheTitleAreAsked() async throws {
    let movieOnly = try addon("manifest_publicdomain", at: "https://ask-movies.test")
    let series = try addon("manifest_helloworld", at: "https://ask-all.test")
    let meta = try addon("manifest_cinemeta", at: "https://ask-meta.test")
    try StubProtocol.route("https://ask-all.test/stream/series/tt0898266%3A9%3A17.json", fixture: "streams_mediafusion_proxy")
    let streams = await client().streams(for: episode, from: [movieOnly, series, meta])
    #expect(streams.count == 2)
    #expect(StubProtocol.requests(to: "ask-movies.test").isEmpty)
    #expect(StubProtocol.requests(to: "ask-meta.test").isEmpty)
    #expect(StubProtocol.requests(to: "ask-all.test") == ["https://ask-all.test/stream/series/tt0898266%3A9%3A17.json"])
}

@Test func aSlowAddonIsCutOffWithoutHoldingUpTheOthers() async throws {
    let hung = try addon("manifest_torrentio_torbox", at: "https://timeout-hung.test")
    let quick = try addon("manifest_bettermetadata", at: "https://timeout-quick.test")
    try StubProtocol.route("https://timeout-hung.test/stream/movie/tt0133093.json", fixture: "streams_torrentio_torbox", delay: 30)
    try StubProtocol.route("https://timeout-quick.test/stream/movie/tt0133093.json", fixture: "streams_mediafusion_proxy")
    let clock = ContinuousClock()
    let start = clock.now
    let streams = await client(timeout: .milliseconds(500)).streams(for: matrix, from: [hung, quick])
    let elapsed = clock.now - start
    #expect(streams.map(\.addonName) == ["Better Metadata", "Better Metadata"])
    #expect(elapsed >= .milliseconds(500))
    #expect(elapsed < .seconds(5))
}

@Test func aBrokenAddonContributesNothing() async throws {
    let failing = try addon("manifest_torrentio_torbox", at: "https://broken-500.test")
    let garbage = try addon("manifest_torrentio_torbox", at: "https://broken-html.test")
    let down = try addon("manifest_torrentio_torbox", at: "https://broken-down.test")
    let working = try addon("manifest_bettermetadata", at: "https://broken-ok.test")
    StubProtocol.route("https://broken-500.test/stream/movie/tt0133093.json", .init(status: 500))
    StubProtocol.route("https://broken-html.test/stream/movie/tt0133093.json", .init(body: Data("<html>".utf8)))
    StubProtocol.route("https://broken-down.test/stream/movie/tt0133093.json", .init(fails: true))
    try StubProtocol.route("https://broken-ok.test/stream/movie/tt0133093.json", fixture: "streams_mediafusion_proxy")
    let streams = await client().streams(for: matrix, from: [failing, garbage, down, working])
    #expect(streams.count == 2)
    #expect(streams.allSatisfy { $0.addonName == "Better Metadata" })
}

@Test func noAddonsMeansNoStreams() async {
    #expect(await client().streams(for: matrix, from: []).isEmpty)
}
