import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
import ZenCache
import ZenCore

/// Serves a 400x600 PNG for every request after a short delay, and counts requests per URL.
final class ImageStub: URLProtocol, @unchecked Sendable {
    static let requests = Mutex<[URL: Int]>([:])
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

    static func count(_ url: URL) -> Int { requests.withLock { $0[url, default: 0] } }

    static var session: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ImageStub.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        Self.requests.withLock { $0[url, default: 0] += 1 }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { [self] in
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Self.png)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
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

@Test func eachWidthIsItsOwnImage() async throws {
    let server = FakeServer()
    let cache = ArtworkCache(directory: temporaryCache(), server: server, session: ImageStub.session)
    let ref = poster()
    let small = try await cache.image(ref, width: 100)
    let large = try await cache.image(ref, width: 300)
    #expect((small.width, large.width) == (100, 300))
    #expect(ImageStub.count(server.imageURL(ref, maxWidth: 300)) == 1)
}
