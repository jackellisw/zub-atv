import Foundation
import Testing
import ZenCore
@testable import JellyfinKit

// The details page's extras from recorded `/Items?ids=…&fields=People,MediaSources` answers.
// details_dv_truehd_atmos and details_hdr10_dts_hd_ma are derived from real recordings by
// scripts/test-server/derive-format-fixtures.py, since ffmpeg cannot encode Atmos or DTS-HD MA.

private func fixture(_ name: String) throws -> QueryResultDTO<ItemDTO> {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Wire.decode(QueryResultDTO<ItemDTO>.self, from: Data(contentsOf: url))
}

/// The details of a movie, whose people and format both come from its own row.
private func movie(_ name: String) throws -> ItemDetails {
    let result = try fixture(name)
    let id = ItemID(rawValue: try #require(result.Items.first).Id)
    return result.details(item: id, media: id)
}

@Test func dolbyVisionWithTrueHDAtmos() throws {
    let format = try #require(try movie("details_dv_truehd_atmos").format)
    #expect(format.resolution == .uhd)
    #expect(format.range == .dolbyVision(profile: 8, compatibleWith: .hdr10))
    #expect(format.videoCodec == "hevc")
    // The Atmos track wins over the compatibility AC-3 track.
    #expect(format.audio == AudioFormat(codec: .trueHD(atmos: true), channels: 8))
    #expect(format.badges == ["4K", "Dolby Vision", "Dolby Atmos"])
}

@Test func hdr10WithDTSHDMasterAudio() throws {
    let format = try #require(try movie("details_hdr10_dts_hd_ma").format)
    #expect(format.range == .hdr10)
    // The 7.1 lossless track wins over the DTS core 5.1 listed first.
    #expect(format.audio == AudioFormat(codec: .dtsHDMA, channels: 8))
    #expect(format.versions == 2)
    #expect(format.badges == ["4K", "HDR10", "DTS-HD MA 7.1", "2 Versions"])
}

@Test func sdrWithAACStereo() throws {
    let format = try #require(try movie("details_plain_mp4").format)
    #expect(format.resolution == .hd)
    #expect(format.range == .sdr)
    #expect(format.audio == AudioFormat(codec: .aac, channels: 2))
    #expect(format.badges == ["HD", "2.0"])
}

@Test func hdrDemoOnTheTestServer() throws {
    let format = try #require(try movie("details_hdr_demo").format)
    #expect(format.badges == ["4K", "HDR10", "5.1"])
}

@Test func atmosAndDTSXComeFromProfileOrTitle() {
    func codec(_ codec: String, profile: String? = nil, spatial: String? = nil, display: String? = nil, title: String? = nil) -> AudioFormat.Codec {
        MediaStreamDTO(Index: 1, Type: "Audio", Codec: codec, Title: title, DisplayTitle: display, Profile: profile, AudioSpatialFormat: spatial).audioFormat.codec
    }
    #expect(codec("eac3", profile: "Dolby Digital Plus + Dolby Atmos") == .eac3(atmos: true))
    #expect(codec("eac3", spatial: "DolbyAtmos") == .eac3(atmos: true))
    #expect(codec("eac3", display: "English - Dolby Digital+ - 5.1") == .eac3(atmos: false))
    // Emby sends no AudioSpatialFormat; the file's own track title still says so.
    #expect(codec("truehd", title: "English Atmos") == .trueHD(atmos: true))
    #expect(codec("truehd", display: "English TRUEHD 7.1") == .trueHD(atmos: false))
    #expect(codec("dts", profile: "DTS-HD MA + DTS:X") == .dtsX)
    #expect(codec("dts", spatial: "DTSX") == .dtsX)
    #expect(codec("dts", profile: "DTS-HD MA") == .dtsHDMA)
    #expect(codec("dts", profile: "DTS-HD HRA") == .dts)
    #expect(codec("pcm_s24le") == .pcm)
    #expect(codec("mp3") == .other("mp3"))
}

@Test func peopleComeInBillingOrderThenCrew() throws {
    let details = try movie("details_test_pattern")
    #expect(details.people.map(\.name) == ["Ada Lumen", "Rex Calder", "Mira Okafor", "Jon Vale"])
    #expect(details.people.map(\.kind) == [.actor, .actor, .director, .writer])
    #expect(details.people.map(\.role) == ["The Engineer", "The Signal", "Director", "Writer"])
    // Jellyfin sends crew an empty Role, which is no character.
    #expect(details.people[2].character == nil)
    #expect(details.format?.badges == ["HD", "5.1"])
}

@Test func personPhotoIsTheirPrimaryImage() throws {
    let people = try Wire.decode([PersonDTO].self, from: Data("""
    [{"Id":"p1","Name":"Ada Lumen","Role":"Lead","Type":"Actor","PrimaryImageTag":"tag1"},
     {"Id":"p2","Name":"Kai Brandt","Role":"","Type":"Composer"}]
    """.utf8))
    let person = try #require(people[0].person)
    #expect(person.image == ImageRef(item: "p1", kind: .primary, tag: "tag1"))
    #expect(person.initials == "AL")
    #expect(people[1].person == nil)
}

@Test func seriesTakesPeopleFromItselfAndFormatFromTheEpisode() throws {
    let result = try fixture("details_test_show")
    let series = try #require(result.Items.first { $0.Type == "Series" })
    let pilot = try #require(result.Items.first { $0.Type == "Episode" })
    let details = result.details(item: ItemID(rawValue: series.Id), media: ItemID(rawValue: pilot.Id))
    #expect(details.people.map(\.name) == ["Ada Lumen", "Sam Ortiz"])
    #expect(details.format?.badges == ["HD", "2.0"])
    // A series has no file of its own.
    #expect(result.details(item: ItemID(rawValue: series.Id), media: nil).format == nil)
}

@Test func similarAndPersonTitlesAreLibraryRows() throws {
    let similar = try fixture("similar_test_pattern").Items.compactMap { $0.mediaItem() }
    #expect(similar.map(\.name) == ["HDR Demo", "Plain MP4"])
    #expect(similar.allSatisfy { $0.images.ref(.primary, of: $0.id) != nil })
    let titles = try fixture("person_titles").Items.compactMap { $0.mediaItem() }
    #expect(titles.map(\.name) == ["Test Show", "HDR Demo", "Test Pattern"])
    #expect(titles.map(\.kind) == [.series, .movie, .movie])
}

@Test func theFooterDescribesTheFilePlayStarts() throws {
    let format = try #require(try movie("details_test_pattern").format)
    #expect(format.file.name == "Test Pattern (2020).mkv")
    // Play starts the default English AAC track, not the French AC-3 5.1 the badge names.
    #expect(format.file.audio == AudioFormat(codec: .aac, channels: 2))
    #expect(format.fileFacts == ["71.1 MB", "H.264", "(1080p)", "AAC 2.0", "3.2 Mbps", "23.976 fps"])
    #expect([MediaSourceDTO].fileName(#"D:\Media\Film (2001)\Film.mkv"#) == "Film.mkv")
}

@Test func factsComeFromTheTitlesRow() throws {
    let json = """
    {"Items": [{"Id": "s1", "Type": "Series", "Status": "Ended", "EndDate": "2019-05-19T00:00:00.0000000Z",
      "Studios": [{"Name": "HBO", "Id": "x"}, {"Name": ""}], "ProductionLocations": ["United States of America"]}]}
    """
    let result = try Wire.decode(QueryResultDTO<ItemDTO>.self, from: Data(json.utf8))
    let facts = result.details(item: "s1", media: nil).facts
    #expect(facts == TitleFacts(studios: ["HBO"], countries: ["United States of America"], status: .ended, endYear: 2019))
    // A recorded movie with no studios or countries says nothing.
    #expect(try movie("details_test_pattern").facts == TitleFacts())
}
