import Foundation
import Testing
import ZenCache
import ZenCore

private func sortedByName(_ items: [MediaItem]) -> [MediaItem] {
    items.sorted { ($0.sortName.lowercased(), $0.id.rawValue) < ($1.sortName.lowercased(), $1.id.rawValue) }
}

/// The store holds exactly what the server holds, row for row.
private func expectMirrors(_ store: LibraryStore, _ server: FakeServer, sourceLocation: SourceLocation = #_sourceLocation) throws {
    let serverMovies = server.items(in: movies).filter { $0.kind == .movie }
    #expect(try store.fetch(.items(in: movies, sortedBy: .name)) == sortedByName(serverMovies), sourceLocation: sourceLocation)
    for item in server.items(in: movies) + server.items(in: shows) {
        #expect(try store.fetch(.item(item.id)) == item, sourceLocation: sourceLocation)
    }
}

private func manyMovies(_ count: Int) -> [MediaItem] {
    (0..<count).map { movie(ItemID(rawValue: String(format: "m%03d", $0)), "Movie \($0)", added: $0) }
}

@Test func fullSyncStoresEveryItemPageByPage() async throws {
    let server = FakeServer(libraries: [movies, shows], items: sampleItems() + manyMovies(25))
    server.state.withLock { $0.pageSize = 4 }
    let store = try LibraryStore(directory: temporaryCache())
    #expect(try store.fetch(.lastSynced(movies.id)) == nil)
    try await LibrarySync(server: server, store: store).sync()
    try expectMirrors(store, server)
    #expect(try store.fetch(.items(in: movies, sortedBy: .name)).count == 29)
    #expect(try store.fetch(.episodes(of: "s1-1")).map(\.id) == ["e1", "e2"])
    #expect(try store.fetch(.lastSynced(movies.id)) != nil)
    #expect(server.fetched.isEmpty)
}

@Test func laterSyncsSweepAndFetchOnlyNewOrEditedItems() async throws {
    let server = FakeServer(libraries: [movies, shows], items: sampleItems())
    let store = try LibraryStore(directory: temporaryCache())
    let sync = LibrarySync(server: server, store: store)
    try await sync.sync()
    #expect(server.fullPulls == 2)

    let progress = UserData(position: 300, lastPlayed: date(20))
    server.setUserData(progress, for: "m4")
    server.put([
        movie("m1", "The Matrix Reloaded", sortName: "matrix reloaded", added: 3),
        episode("e4", "Grilled", series: "s1", seriesName: "Breaking Bad", season: "s1-2", seasonNumber: 2, number: 2, added: 21),
    ])
    try await sync.sync()

    #expect(server.fullPulls == 2)
    #expect(Set(server.fetched) == ["m1", "e4"])
    try expectMirrors(store, server)
    #expect(try store.fetch(.continueWatching(limit: 5)).map(\.id) == ["m4"])
    #expect(try store.fetch(.item("m4"))?.userData == progress)
    #expect(try store.fetch(.recentlyAdded(limit: 1)).map(\.id) == ["e4"])
    #expect(try store.fetch(.search("reloaded")).map(\.id) == ["m1"])
}

@Test func rerunAfterFailedFetchConverges() async throws {
    let server = FakeServer(libraries: [movies], items: manyMovies(10))
    let directory = temporaryCache()
    try await LibrarySync(server: server, store: try LibraryStore(directory: directory)).sync()

    server.put([movie("m003", "Edited", added: 3), movie("m100", "New", added: 100)])
    server.setUserData(UserData(played: true), for: "m004")
    server.remove(["m005"])
    server.state.withLock { $0.failNextFetch = true }
    let crashed = LibrarySync(server: server, store: try LibraryStore(directory: directory))
    await #expect(throws: FakeError.self) { try await crashed.sync() }

    let store = try LibraryStore(directory: directory)
    try await LibrarySync(server: server, store: store).sync()
    #expect(server.fullPulls == 1)
    try expectMirrors(store, server)
}

@Test func syncDeletesItemsTheServerNoLongerLists() async throws {
    let server = FakeServer(libraries: [movies, shows], items: sampleItems())
    let store = try LibraryStore(directory: temporaryCache())
    let sync = LibrarySync(server: server, store: store)
    try await sync.sync()

    server.remove(["m1", "e3"])
    try await sync.sync()

    #expect(try store.fetch(.item("m1")) == nil)
    #expect(try store.fetch(.item("e3")) == nil)
    #expect(try store.fetch(.search("matrix")).isEmpty)
    try expectMirrors(store, server)
}

@Test func searchForgetsDeletedItemsWhenRowsAreReused() async throws {
    let server = FakeServer(libraries: [movies], items: [movie("a", "Alpha")])
    let store = try LibraryStore(directory: temporaryCache())
    let sync = LibrarySync(server: server, store: store)
    try await sync.sync()
    server.remove(["a"])
    try await sync.sync()
    server.put([movie("b", "Beta")])
    try await sync.sync()

    #expect(try store.fetch(.search("alpha")).isEmpty)
    #expect(try store.fetch(.search("beta")).map(\.id) == ["b"])
}

@Test func syncDropsLibrariesTheServerRemoved() async throws {
    let server = FakeServer(libraries: [movies, shows], items: sampleItems())
    let store = try LibraryStore(directory: temporaryCache())
    let sync = LibrarySync(server: server, store: store)
    #expect(try store.fetch(.libraries).isEmpty)
    try await sync.sync()
    #expect(try store.fetch(.libraries) == [movies, shows])

    server.state.withLock { $0.libraries = [shows] }
    try await sync.sync()

    #expect(try store.fetch(.libraries) == [shows])
    #expect(try store.fetch(.items(in: movies, sortedBy: .name)).isEmpty)
    #expect(try store.fetch(.items(in: shows, sortedBy: .name)).map(\.id) == ["s1"])
}

@Test func rerunAfterCrashBetweenPagesConverges() async throws {
    let directory = temporaryCache()
    let server = FakeServer(libraries: [movies], items: manyMovies(10))
    server.state.withLock { $0.pageSize = 3; $0.failAfterPages = 2 }

    let crashed = LibrarySync(server: server, store: try LibraryStore(directory: directory))
    await #expect(throws: FakeError.self) { try await crashed.sync() }
    guard case .failed = await crashed.state else { Issue.record("expected failed state"); return }

    // While the app is down, the server deletes a movie already written and edits another.
    server.remove(["m001"])
    server.put([movie("m002", "Renamed", added: 2)])

    let store = try LibraryStore(directory: directory)
    try await LibrarySync(server: server, store: store).sync()

    #expect(server.fullPulls == 2)
    try expectMirrors(store, server)
    #expect(try store.fetch(.item("m001")) == nil)
}

@Test func concurrentSyncCallsShareOneRun() async throws {
    let server = FakeServer(libraries: [movies], items: manyMovies(5))
    let sync = LibrarySync(server: server, store: try LibraryStore(directory: temporaryCache()))
    async let first: Void = sync.sync()
    async let second: Void = sync.sync()
    _ = try await (first, second)
    #expect(server.fullPulls == 1)
}

@Test func stateReportsProgressThenIdle() async throws {
    let server = FakeServer(libraries: [movies], items: manyMovies(6))
    server.state.withLock { $0.pageSize = 2 }
    let sync = LibrarySync(server: server, store: try LibraryStore(directory: temporaryCache()))
    let states = await sync.states()
    try await sync.sync()

    var progress: [SyncProgress] = []
    for await state in states {
        switch state {
        case .syncing(let p): progress.append(p)
        case .failed(let error): Issue.record(error)
        case .idle where progress.isEmpty: continue
        case .idle: break
        }
        if case .idle = state { break }
    }
    #expect(progress.contains(SyncProgress(library: "Movies", itemsSynced: 6)))
    #expect(progress.map(\.itemsSynced) == progress.map(\.itemsSynced).sorted())
}
