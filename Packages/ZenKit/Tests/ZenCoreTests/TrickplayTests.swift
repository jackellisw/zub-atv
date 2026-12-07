import Testing
@testable import ZenCore

@Test func locatesThumbnailAcrossSheets() {
    let m = TrickplayManifest(thumbnailWidth: 320, thumbnailHeight: 180, columns: 10, rows: 10, count: 250, interval: 10, sheetURLTemplate: "http://x/{sheet}.jpg")
    #expect(m.locate(0) == (0, 0, 0))
    #expect(m.locate(115) == (0, 1, 1))
    #expect(m.locate(1005) == (1, 0, 0))
    #expect(m.locate(99_999) == (2, 9, 4))
    #expect(m.sheetURL(2)?.absoluteString == "http://x/2.jpg")
}
