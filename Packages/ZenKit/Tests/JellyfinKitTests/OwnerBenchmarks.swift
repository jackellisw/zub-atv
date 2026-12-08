import Foundation
import Testing
import ZenCache
import ZenCore
import JellyfinKit

// Times sync against a real server, read only: GET requests, plus whatever LibrarySync writes to a
// temporary local store. Runs only with ZEN_OWNER_ENV set to a file holding OWNER_JELLYFIN_URL,
// OWNER_JELLYFIN_USER, OWNER_JELLYFIN_USER_ID and OWNER_JELLYFIN_TOKEN:
//
//     ZEN_OWNER_ENV=/path/to/owner.env swift test -c release --filter OwnerBenchmarks

private let owner: [String: String]? = {
    guard let path = ProcessInfo.processInfo.environment["ZEN_OWNER_ENV"],
          let text = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
    return Dictionary(text.split(separator: "\n").compactMap { line in
        let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }, uniquingKeysWith: { $1 })
}()

/// Requests and response bytes seen by one URLSession, from its task metrics.
private final class Traffic: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var started = 0, finished = 0, wire: Int64 = 0, decoded: Int64 = 0

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        lock.withLock { started += 1 }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        lock.withLock {
            finished += 1
            for transaction in metrics.transactionMetrics {
                wire += transaction.countOfResponseBodyBytesReceived
                decoded += transaction.countOfResponseBodyBytesAfterDecoding
            }
        }
    }

    /// Waits for every started task's metrics, then returns the totals and starts over.
    func take() async -> (requests: Int, wire: Int64, decoded: Int64) {
        for _ in 0..<100 where lock.withLock({ finished < started }) { try? await Task.sleep(for: .milliseconds(10)) }
        return lock.withLock {
            defer { started = 0; finished = 0; wire = 0; decoded = 0 }
            return (finished, wire, decoded)
        }
    }
}

private func seconds(_ d: Duration) -> Double { Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18 }
private func mb(_ bytes: Int64) -> String { String(format: "%.2f MB", Double(bytes) / 1e6) }

@Suite(.serialized, .enabled(if: owner != nil, "needs ZEN_OWNER_ENV=<path to owner.env>"))
struct OwnerBenchmarks {
    private let traffic = Traffic()
    let server: JellyfinServer
    let clock = ContinuousClock()

    init() throws {
        let env = try #require(owner)
        let account = Account(
            kind: .jellyfin, server: "owner", serverName: "owner",
            baseURL: try #require(env["OWNER_JELLYFIN_URL"].flatMap(URL.init(string:))),
            user: UserID(rawValue: try #require(env["OWNER_JELLYFIN_USER_ID"])),
            userName: env["OWNER_JELLYFIN_USER"] ?? "", token: try #require(env["OWNER_JELLYFIN_TOKEN"])
        )
        let session = URLSession(configuration: .ephemeral, delegate: traffic, delegateQueue: nil)
        server = JellyfinServer(account: account, device: ClientDevice(name: "Zen benchmark", id: "zen-owner-benchmark", appVersion: "0.1"), session: session)
    }

    /// Runs `body` three times and prints wall time, requests and bytes for each run.
    private func measure(_ label: String, _ body: () async throws -> String) async throws {
        _ = await traffic.take()
        for run in 1...3 {
            var detail = ""
            let elapsed = try await clock.measure { detail = try await body() }
            let t = await traffic.take()
            print(String(format: "OWNER %@ run %d: %.2f s, %d requests, %@ on the wire, %@ decoded, %@",
                         label, run, seconds(elapsed), t.requests, mb(t.wire), mb(t.decoded), detail))
        }
    }

    private func counts(_ kinds: [ItemKind], unique: Int) -> String {
        let byKind = Dictionary(grouping: kinds, by: \.self).mapValues(\.count)
        let parts = [ItemKind.movie, .series, .season, .episode].map { "\(byKind[$0] ?? 0) \($0.rawValue)" }
        return "\(kinds.count) items (\(unique) unique): " + parts.joined(separator: ", ")
    }

    @Test func libraries() async throws {
        try await measure("libraries()") {
            let libraries = try await server.libraries()
            return libraries.map { "\($0.name) [\($0.kind.rawValue)]" }.joined(separator: ", ")
        }
    }

    @Test func allItems() async throws {
        let libraries = try await server.libraries()
        try await measure("allItems") {
            var kinds: [ItemKind] = [], ids = Set<ItemID>()
            for library in libraries {
                for try await page in server.allItems(in: library) {
                    kinds += page.map(\.kind); ids.formUnion(page.map(\.id))
                }
            }
            return counts(kinds, unique: ids.count)
        }
    }

    @Test func fingerprints() async throws {
        let libraries = try await server.libraries()
        try await measure("fingerprints") {
            var total = 0, ids = Set<ItemID>()
            for library in libraries {
                let prints = try await server.fingerprints(in: library)
                total += prints.count; ids.formUnion(prints.map(\.id))
            }
            return "\(total) fingerprints (\(ids.count) unique)"
        }
    }

    /// One full pull plus sweep into an empty store, then three sweeps with nothing changed.
    @Test func librarySync() async throws {
        let caches = FileManager.default.temporaryDirectory.appending(path: "zen-owner-bench-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: caches) }
        let store = try LibraryStore(directory: CacheDirectory(account: server.account.key, caches: caches))
        let sync = LibrarySync(server: server, store: store)
        let libraries = try await server.libraries()
        _ = await traffic.take()
        for run in 1...4 {
            let elapsed = try await clock.measure { try await sync.sync() }
            let t = await traffic.take()
            let rows = try libraries.map { try store.fetch(.items(in: $0, sortedBy: .name)).count }.reduce(0, +)
            print(String(format: "OWNER LibrarySync.sync() %@ %d: %.2f s, %d requests, %@ on the wire, %@ decoded, %d movies and series stored",
                         run == 1 ? "first run (full pull + sweep)" : "sweep only, run", run == 1 ? 1 : run - 1,
                         seconds(elapsed), t.requests, mb(t.wire), mb(t.decoded), rows))
        }
    }
}
