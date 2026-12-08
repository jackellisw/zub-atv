import CoreGraphics
import Foundation
import ImageIO
import Synchronization
import Testing
import UniformTypeIdentifiers
import ZenCore
@testable import ZenPlayer

/// 3x2 cells of 8x4 px per sheet, 10 thumbnails ten seconds apart: sheet 0 holds 0-50 s, sheet 1 60-90 s.
private let manifest = TrickplayManifest(
    thumbnailWidth: 8, thumbnailHeight: 4, columns: 3, rows: 2, count: 10, interval: 10,
    sheetURLTemplate: "https://server/Trickplay/320/{sheet}.jpg?ApiKey=k"
)

/// Thumbnail `n` is painted with red = n * 20, green = sheet * 100, so a crop names its cell.
private func sheet(_ number: Int) -> Data {
    let width = manifest.columns * manifest.thumbnailWidth, height = manifest.rows * manifest.thumbnailHeight
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    for cell in 0..<(manifest.columns * manifest.rows) {
        let n = number * manifest.columns * manifest.rows + cell
        context.setFillColor(red: CGFloat(n * 20) / 255, green: CGFloat(number * 100) / 255, blue: 0, alpha: 1)
        // CoreGraphics counts rows from the bottom; image rows count from the top.
        let row = cell / manifest.columns, column = cell % manifest.columns
        context.fill(CGRect(
            x: column * manifest.thumbnailWidth, y: height - (row + 1) * manifest.thumbnailHeight,
            width: manifest.thumbnailWidth, height: manifest.thumbnailHeight
        ))
    }
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

/// Serves sheets and counts requests per sheet number.
private final class SheetServer: Sendable {
    let requests = Mutex<[Int]>([])
    let failing = Mutex<Set<Int>>([])

    var fetch: TrickplayThumbnails.Fetch {
        { url in
            let number = Int(url.lastPathComponent.split(separator: ".")[0])!
            self.requests.withLock { $0.append(number) }
            if self.failing.withLock({ $0.contains(number) }) { throw URLError(.timedOut) }
            return sheet(number)
        }
    }

    func count(_ number: Int) -> Int { requests.withLock { $0.filter { $0 == number }.count } }
}

/// Red and green of the crop's centre pixel.
private func colour(_ image: CGImage?) throws -> [Int] {
    let image = try #require(image)
    #expect((image.width, image.height) == (manifest.thumbnailWidth, manifest.thumbnailHeight))
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
    return [Int(pixel[0]), Int(pixel[1])]
}

@Test func thumbnailsAreCutFromTheRightCellOfTheRightSheet() async throws {
    let server = SheetServer()
    let thumbnails = TrickplayThumbnails(manifest: manifest, fetch: server.fetch)
    #expect(try colour(await thumbnails.thumbnail(at: 0)) == [0, 0])
    #expect(try colour(await thumbnails.thumbnail(at: 47)) == [80, 0], "thumbnail 4: second row, second column")
    #expect(try colour(await thumbnails.thumbnail(at: 75)) == [140, 100], "thumbnail 7, on sheet 1")
    #expect(try colour(await thumbnails.thumbnail(at: 500)) == [180, 100], "past the end: the last thumbnail")
}

@Test func eachSheetIsFetchedOnceAndTheNextOneAhead() async throws {
    let server = SheetServer()
    let thumbnails = TrickplayThumbnails(manifest: manifest, fetch: server.fetch)
    _ = await thumbnails.thumbnail(at: 10)
    _ = await thumbnails.thumbnail(at: 20)
    #expect(server.count(0) == 1)
    #expect(server.count(1) == 0, "the front half of sheet 0 does not need sheet 1 yet")

    _ = await thumbnails.thumbnail(at: 40)
    try await Task.sleep(for: .milliseconds(100))
    #expect(server.count(1) == 1, "the back half of sheet 0 loads sheet 1 ahead")
    _ = await thumbnails.thumbnail(at: 60)
    #expect(server.count(1) == 1)
}

@Test func aFailedSheetIsFetchedAgainNextTime() async throws {
    let server = SheetServer()
    server.failing.withLock { $0 = [0] }
    let thumbnails = TrickplayThumbnails(manifest: manifest, fetch: server.fetch)
    #expect(await thumbnails.thumbnail(at: 0) == nil)
    server.failing.withLock { $0 = [] }
    #expect(try colour(await thumbnails.thumbnail(at: 0)) == [0, 0])
    #expect(server.count(0) == 2)
}

@Test func onlyTheMostRecentSheetsStayCached() async throws {
    let server = SheetServer()
    let thumbnails = TrickplayThumbnails(manifest: manifest, cachedSheets: 1, fetch: server.fetch)
    _ = await thumbnails.thumbnail(at: 0)
    _ = await thumbnails.thumbnail(at: 70)
    _ = await thumbnails.thumbnail(at: 0)
    #expect(server.count(0) == 2, "sheet 0 was dropped to make room for sheet 1")
}
