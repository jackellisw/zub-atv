import Foundation
import Synchronization
@testable import AddonKit

// Responses recorded from real addons on 2026-12-07 (manifest_cinemeta, manifest_helloworld,
// manifest_publicdomain, manifest_bettermetadata, streams_helloworld_*, streams_publicdomain_*,
// streams_bettermetadata) plus synthetic Torrentio, Comet and MediaFusion responses built from
// docs/research/seerr-addons.md B6 (manifest_torrentio_torbox, streams_torrentio_torbox,
// streams_comet_mixed, streams_mediafusion_proxy, manifest_configuration_required).

func fixture(_ name: String) throws -> Data {
    guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures") else {
        throw CocoaError(.fileNoSuchFile)
    }
    return try Data(contentsOf: url)
}

func manifest(_ name: String) throws -> AddonManifest {
    try JSONDecoder().decode(AddonManifest.self, from: fixture(name))
}

func addon(_ manifestName: String, at link: String) throws -> InstalledAddon {
    InstalledAddon(manifestURL: InstalledAddon.manifestURL(fromLink: link)!, manifest: try manifest(manifestName))
}

func playable(_ streamsName: String, from addon: InstalledAddon) throws -> [AddonStream] {
    try JSONDecoder().decode(StreamResponse.self, from: fixture(streamsName)).playable(from: addon)
}

/// Answers requests from a table keyed by full URL, so tests never touch the network.
/// Each test uses its own host, so tests running in parallel never share routes.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var body = Data()
        var delay: TimeInterval = 0
        var fails = false
    }

    private static let routes = Mutex<[String: Reply]>([:])
    private static let seen = Mutex<[String]>([])

    static func route(_ url: String, _ reply: Reply) { routes.withLock { $0[url] = reply } }
    static func route(_ url: String, fixture name: String, delay: TimeInterval = 0) throws {
        route(url, Reply(body: try fixture(name), delay: delay))
    }
    /// Every URL requested so far whose host is `host`.
    static func requests(to host: String) -> [String] {
        seen.withLock { $0.filter { URL(string: $0)?.host == host } }
    }

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return URLSession(configuration: configuration)
    }()

    private let stopped = Mutex(false)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        Self.seen.withLock { $0.append(url.absoluteString) }
        let reply = Self.routes.withLock { $0[url.absoluteString] } ?? Reply(status: 404)
        DispatchQueue.global().asyncAfter(deadline: .now() + reply.delay) { [self] in
            guard !stopped.withLock({ $0 }) else { return }
            if reply.fails {
                client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
                return
            }
            let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        stopped.withLock { $0 = true }
    }
}

final class MemoryStore: KeyValueStore {
    private let values = Mutex<[String: Data]>([:])
    func data(forKey key: String) -> Data? { values.withLock { $0[key] } }
    func setData(_ data: Data, forKey key: String) { values.withLock { $0[key] = data } }
}
