import Foundation
import Testing
import ZenCore
@testable import ZenPlayer

private func movie(chapters: [Chapter] = [], subtitles: [SubtitleTrack] = []) -> PlaybackSource {
    PlaybackSource(
        url: URL(string: "http://server/m.mkv")!, origin: .addon(addonID: "a", contentID: "c"), title: "Test Pattern", runtime: 180,
        video: VideoTrack(codec: "hevc", width: 3840, height: 2160, frameRate: 23.976, bitDepth: 10, range: .hdr10),
        audio: [AudioTrack(index: 1, language: "eng", codec: "eac3", channels: 6), AudioTrack(index: 2, language: "fra", codec: "ac3", channels: 2)],
        subtitles: subtitles, chapters: chapters
    )
}

private func state(position: TimeInterval = 0, subtitle: Int? = nil, endsAt: Date? = nil) -> PlayerPanel.State {
    PlayerPanel.State(
        position: position, duration: 180, audio: 1, subtitle: subtitle, showsStats: false, clickSkipsChapters: false,
        engine: .mpv, endsAt: endsAt
    )
}

@Test func tabsWithNothingToShowAreLeftOut() {
    let panel = PlayerPanel(source: movie(), state: state())
    #expect(panel.tabs.map(\.tab) == [.info, .subtitles, .audio, .video], "no chapters, no Chapters tab")
    let withChapters = PlayerPanel(source: movie(chapters: [Chapter(start: 0, name: "One")]), state: state())
    #expect(withChapters.tabs.map(\.tab) == PanelTab.allCases)
}

@Test func subtitlesOfferOffAndMarkTheShownTrack() {
    let english = SubtitleTrack(index: 3, language: "eng", codec: "subrip")
    let panel = PlayerPanel(source: movie(subtitles: [english]), state: state(subtitle: 3))
    let rows = panel.sections(for: .subtitles).flatMap(\.rows)
    #expect(rows.map(\.title) == ["Off", "English"])
    #expect(rows.map(\.isSelected) == [false, true])
    #expect(rows[1].control == .choice(.subtitle(3), selected: true))
    let unknown = PlayerPanel(source: movie(subtitles: [english]), state: state(subtitle: 9))
    #expect(unknown.sections(for: .subtitles).flatMap(\.rows).first?.isSelected == true, "a track the source does not list shows as Off")
}

@Test func theChapterPlayingIsTheCurrentCard() {
    let chapters = [Chapter(start: 0, name: "Cold Open"), Chapter(start: 30, name: nil), Chapter(start: 60, name: "Finale")]
    let panel = PlayerPanel(source: movie(chapters: chapters), state: state(position: 45))
    let cards = panel.sections(for: .chapters)[1].rows
    #expect(cards.map(\.title) == ["Cold Open", "Chapter 2", "Finale"])
    #expect(cards.map(\.detail) == ["0:00", "0:30", "1:00"])
    #expect(cards.map(\.isSelected) == [false, true, false])
    #expect(cards[2].control == .chapter(.chapter(60), start: 60, current: false))
}

@Test func infoNamesTheFormatAndWhenPlaybackEnds() {
    let ends = Date(timeIntervalSince1970: 1_000_000)
    let panel = PlayerPanel(source: movie(), state: state(endsAt: ends))
    let rows = Dictionary(uniqueKeysWithValues: panel.sections(for: .info).flatMap(\.rows).map { ($0.id, $0.detail) })
    #expect(rows["info.video"] == "4K · HEVC · HDR10 · 10-bit · 23.976 fps")
    #expect(rows["info.audio"] == "English · Dolby Digital+ · 5.1")
    #expect(rows["info.engine"] == "mpv")
    #expect(rows["info.runtime"] == "3:00")
    #expect(rows["info.endsAt"] == Clock.timeOfDay(ends))
}

@Test func playbackEndsAfterTheTimeLeftAtTheSpeedPlaying() {
    let now = Date(timeIntervalSince1970: 0)
    #expect(Clock.endsAt(position: 60, duration: 180, now: now) == Date(timeIntervalSince1970: 120))
    #expect(Clock.endsAt(position: 60, duration: 180, speed: 2, now: now) == Date(timeIntervalSince1970: 60))
    #expect(Clock.endsAt(position: 200, duration: 180, now: now) == now, "past the end, it ends now")
    #expect(Clock.endsAt(position: 0, duration: nil, now: now) == nil)
}
