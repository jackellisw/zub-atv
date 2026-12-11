import Foundation
import Testing
import ZenCore
@testable import EmbyKit

// The details page's extras from answers recorded by scripts/test-server/capture-emby-fixtures.py.

private func fixture(_ name: String) throws -> QueryResultDTO<ItemDTO> {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Wire.decode(QueryResultDTO<ItemDTO>.self, from: Data(contentsOf: url))
}

@Test func peopleAndFormat() throws {
    let result = try fixture("details_test_pattern")
    let id = ItemID(rawValue: try #require(result.Items.first).Id)
    let details = result.details(item: id, media: id)
    #expect(details.people.map(\.name) == ["Ada Lumen", "Rex Calder", "Mira Okafor", "Jon Vale"])
    // Emby leaves out a crew member's Role rather than sending it empty.
    #expect(details.people.map(\.role) == ["The Engineer", "The Signal", "Director", "Writer"])
    #expect(details.format?.badges == ["HD", "5.1"])
}

@Test func personTitles() throws {
    let titles = try fixture("person_titles").Items.compactMap { $0.mediaItem() }
    #expect(titles.map(\.name) == ["Test Show", "HDR Demo", "Test Pattern"])
}

@Test func theFooterDescribesTheFilePlayStarts() throws {
    let result = try fixture("details_test_pattern")
    let id = ItemID(rawValue: try #require(result.Items.first).Id)
    let format = try #require(result.details(item: id, media: id).format)
    #expect(format.file.name == "Test Pattern (2020).mkv")
    #expect(format.fileFacts == ["71.1 MB", "H.264", "(1080p)", "AAC 2.0", "3.2 Mbps", "23.976 fps"])
}
