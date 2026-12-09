import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
import ZenCache
import ZenCore

/// Serves a 400x600 PNG for every request after a short delay, or, for a URL the test
/// holds, once it releases it. Records every request in the order it reached the server,
/// and the ones cancelled before their response.
final class ImageStub: URLProtocol, @unchecked Sendable {
    struct State {
        var started: [URL] = []
        var cancelled: [URL] = []
        var held: Set<URL> = []
        var waiting: [URL: ImageStub] = [:]
    }

    static let state = Mutex(State())
    private let finished = Mutex(false)
    static let png: Data = {
        let context = CGContext(data: nil, width: 400, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }()

    static func count(_ url: URL) -> Int { state.withLock { $0.started.count { $0 == url } } }
    static func started(_ url: URL) -> Bool { count(url) > 0 }
    static func wasCancelled(_ url: URL) -> Bool { state.withLock { $0.cancelled.contains(url) } }
    /// Where `url` first reached the server among all requests so far.
    static func order(_ url: URL) -> Int? { state.withLock { $0.started.firstIndex(of: url) } }

    /// Requests for `url` get no response until `release(url)`.
    static func hold(_ url: URL) { state.withLock { _ = $0.held.insert(url) } }

    static func release(_ url: URL) {
        let request = state.withLock { s in
            s.held.remove(url)
            return s.waiting.removeValue(forKey: url)
        }
        request?.respond()
    }

    static var session: URLSession { session(connections: 6) }

    /// A session that opens at most `connections` connections to a host.
    static func session(connections: Int) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ImageStub.self]
        configuration.httpMaximumConnectionsPerHost = connections
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let held = Self.state.withLock { s in
            s.started.append(url)
            guard s.held.contains(url) else { return false }
            s.waiting[url] = self
            return true
        }
        guard !held else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { [self] in respond() }
    }

    private func respond() {
        guard finished.withLock({ done in defer { done = true }; return !done }) else { return }
        let url = request.url!
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.png)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession calls this when a request ends either way; before a response, it was cancelled.
    override func stopLoading() {
        guard finished.withLock({ done in defer { done = true }; return !done }) else { return }
        Self.state.withLock { $0.cancelled.append(request.url!) }
    }
}

/// Waits up to two seconds for `condition`.
private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

private func poster() -> ImageRef { ImageRef(item: ItemID(rawValue: UUID().uuidString), kind: .primary, tag: "t1") }

@Test func concurrentLoadsOfOneImageShareOneRequest() async throws {
    let server = FakeServer()
    let cache = ArtworkCache(directory: temporaryCache(), server: server, session: ImageStub.session)
    let ref = poster()
    async let a = cache.image(ref, width: 200)
    async let b = cache.image(ref, width: 200)
    async let c = cache.image(ref, width: 200)
    let images = try await [a, b, c]
    #expect(ImageStub.count(server.imageURL(ref, maxWidth: 200)) == 1)
    #expect(images.allSatisfy { $0.width == 200 && $0.height == 300 })
}

@Test func secondLoadAfterRelaunchReadsDisk() async throws {
    let server = FakeServer()
    let directory = temporaryCache()
    let ref = poster()
    _ = try await ArtworkCache(directory: directory, server: server, session: ImageStub.session).image(ref, width: 100)

    let relaunched = ArtworkCache(directory: directory, server: server, session: ImageStub.session)
    #expect(relaunched.cachedImage(ref, width: 100) == nil)
    let image = try await relaunched.image(ref, width: 100)

    #expect(ImageStub.count(server.imageURL(ref, maxWidth: 100)) == 1)
    #expect((image.width, image.height) == (100, 150))
    #expect(relaunched.cachedImage(ref, width: 100) != nil)
}

@Test func aChangedRequestFetchesAgainAfterRelaunch() async throws {
    let server = FakeServer()
    let directory = temporaryCache()
    let ref = poster()
    _ = try await ArtworkCache(directory: directory, server: server, session: ImageStub.session).image(ref, width: 100)

    server.state.withLock { $0.imageQuality = 96 }
    _ = try await ArtworkCache(directory: directory, server: server, session: ImageStub.session).image(ref, width: 100)

    #expect(ImageStub.count(server.imageURL(ref, maxWidth: 100)) == 1)
}

@Test func eachWidthIsItsOwnImage() async throws {
    let server = FakeServer()
    let cache = ArtworkCache(directory: temporaryCache(), server: server, session: ImageStub.session)
    let ref = poster()
    let small = try await cache.image(ref, width: 100)
    let large = try await cache.image(ref, width: 300)
    #expect((small.width, large.width) == (100, 300))
    #expect(ImageStub.count(server.imageURL(ref, maxWidth: 300)) == 1)
}

/// Alpha of the pixel at (x, y), read back by drawing the image into a known RGBA layout.
private func alpha(_ image: CGImage, x: Int, y: Int) -> UInt8 {
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
    return pixel[3]
}

@Test func roundedCornersAreTransparentAndShareTheDownload() async throws {
    let server = FakeServer()
    let cache = ArtworkCache(directory: temporaryCache(), server: server, session: ImageStub.session)
    let ref = poster()
    let square = try await cache.image(ref, width: 200)
    let rounded = try await cache.image(ref, width: 200, cornerRadius: 24)

    #expect((rounded.width, rounded.height) == (200, 300))
    #expect(alpha(rounded, x: 0, y: 0) == 0)
    #expect(alpha(rounded, x: 199, y: 299) == 0)
    #expect(alpha(rounded, x: 100, y: 150) == 255)
    #expect(alpha(square, x: 0, y: 0) == 255)
    #expect(cache.cachedImage(ref, width: 200, cornerRadius: 24) != nil)
    #expect(ImageStub.count(server.imageURL(ref, maxWidth: 200)) == 1)
}

@Test func cancellingTheOnlyCallerCancelsTheRequest() async throws {
    let server = FakeServer()
    let cache = ArtworkCache(directory: temporaryCache(), server: server, session: ImageStub.session)
    let ref = poster()
    let url = server.imageURL(ref, maxWidth: 200)
    ImageStub.hold(url)
    let caller = Task { try await cache.image(ref, width: 200) }
    #expect(await eventually { ImageStub.started(url) })

    caller.cancel()

    await #expect(throws: CancellationError.self) { try await caller.value }
    #expect(await eventually { ImageStub.wasCancelled(url) })
    ImageStub.release(url)
}

@Test func cancellingOneOfTwoCallersKeepsTheRequest() async throws {
    let server = FakeServer()
    let cache = ArtworkCache(directory: temporaryCache(), server: server, session: ImageStub.session)
    let ref = poster()
    let url = server.imageURL(ref, maxWidth: 200)
    ImageStub.hold(url)
    let leaving = Task { try await cache.image(ref, width: 200) }
    let staying = Task { try await cache.image(ref, width: 200, priority: .prefetch) }
    #expect(await eventually { ImageStub.started(url) })
    try await Task.sleep(for: .milliseconds(100))

    leaving.cancel()
    await #expect(throws: CancellationError.self) { try await leaving.value }
    try await Task.sleep(for: .milliseconds(100))
    #expect(!ImageStub.wasCancelled(url))

    ImageStub.release(url)
    let image = try await staying.value
    #expect(image.width == 200)
    #expect(ImageStub.count(url) == 1)
}

@Test func visibleImagesLoadBeforeQueuedPrefetches() async throws {
    let server = FakeServer()
    let cache = ArtworkCache(directory: temporaryCache(), server: server, session: ImageStub.session(connections: 1))
    let first = poster()
    let firstURL = server.imageURL(first, maxWidth: 200)
    ImageStub.hold(firstURL)
    let busy = Task { try await cache.image(first, width: 200) }
    #expect(await eventually { ImageStub.started(firstURL) })

    // The one connection is busy: these queue behind it.
    let prefetched = [poster(), poster()]
    let prefetches = prefetched.map { ref in Task { try await cache.image(ref, width: 200, priority: .prefetch) } }
    try await Task.sleep(for: .milliseconds(100))
    let visible = poster()
    let shown = Task { try await cache.image(visible, width: 200) }
    try await Task.sleep(for: .milliseconds(100))

    ImageStub.release(firstURL)
    _ = try await (busy.value, shown.value)
    for prefetch in prefetches { _ = try await prefetch.value }

    let visibleOrder = try #require(ImageStub.order(server.imageURL(visible, maxWidth: 200)))
    for ref in prefetched {
        let order = try #require(ImageStub.order(server.imageURL(ref, maxWidth: 200)))
        #expect(visibleOrder < order)
    }
}
