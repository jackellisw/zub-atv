import Foundation
import Testing
import ZenCore
@testable import ZenPlayer

private let englishStereo = AudioTrack(index: 1, language: "eng", title: "English Stereo", codec: "aac", channels: 2, isDefault: true)
private let french51 = AudioTrack(index: 2, language: "fre", title: "French 5.1", codec: "ac3", channels: 6)
private let japanese = AudioTrack(index: 3, language: "jpn", codec: "flac", channels: 2)
private let englishSubs = SubtitleTrack(index: 4, language: "eng", title: "English", codec: "subrip")
private let englishForced = SubtitleTrack(index: 5, language: "eng", title: "Signs", codec: "ass", isForced: true)
private let frenchSubs = SubtitleTrack(index: 6, language: "fra", codec: "subrip")
private let frenchDefaultSubs = SubtitleTrack(index: 7, language: "fr", codec: "subrip", isDefault: true)

private func episode(
    of show: ItemID? = "show-a", audio: [AudioTrack] = [englishStereo, french51],
    subtitles: [SubtitleTrack] = [englishSubs, englishForced, frenchSubs]
) -> PlaybackSource {
    PlaybackSource(
        url: URL(string: "http://server/e.mkv")!, origin: .server(item: "e", mediaSourceID: "e", playSessionID: nil),
        title: "Episode", seriesID: show, audio: audio, subtitles: subtitles
    )
}

private func movie(audio: [AudioTrack] = [englishStereo, french51], subtitles: [SubtitleTrack] = [englishSubs, frenchSubs]) -> PlaybackSource {
    episode(of: nil, audio: audio, subtitles: subtitles)
}

private func pick(_ prefs: TrackPreferences, _ source: PlaybackSource) throws -> (audio: Int?, subtitle: Int?) {
    let selection = try #require(prefs.pick(for: source))
    return (selection.audio, selection.subtitle)
}

@Test func withNoMemoryTheFileDefaultsWin() throws {
    let prefs = TrackPreferences()
    #expect(try pick(prefs, movie()) == (1, nil))
    #expect(try pick(prefs, movie(subtitles: [englishSubs, frenchDefaultSubs])) == (1, 7))
    // No default subtitle, but a forced one in the audio's language plays, as mpv would choose.
    #expect(try pick(prefs, episode()) == (1, 5))
    #expect(prefs.pick(for: episode())?.subtitleBasis == .source)
}

@Test func aSubtitleChosenOnOneEpisodePlaysOnTheNext() throws {
    var prefs = TrackPreferences()
    prefs.remember(subtitle: frenchSubs, audio: englishStereo, in: episode())
    let next = try #require(prefs.pick(for: episode()))
    #expect(next.subtitle == 6)
    #expect(next.subtitleBasis == .series)
}

@Test func audioChoicesMatchLanguageCodesWrittenDifferently() throws {
    var prefs = TrackPreferences()
    // Jellyfin writes `fra`, the file said `fre`, an addon might say `fr`.
    prefs.remember(audio: AudioTrack(index: 9, language: "fra", codec: "aac"), in: episode())
    let next = try #require(prefs.pick(for: episode()))
    #expect(next.audio == 2)
    #expect(next.audioBasis == .series)
}

@Test func offAndForcedOnlyAreRemembered() throws {
    var prefs = TrackPreferences()
    prefs.remember(subtitle: nil, audio: englishStereo, in: episode())
    #expect(try pick(prefs, episode()) == (1, nil), "off beats the forced track the file would show")

    prefs.remember(subtitle: englishForced, audio: englishStereo, in: episode())
    #expect(try pick(prefs, episode()) == (1, 5))
    #expect(try pick(prefs, episode(subtitles: [englishSubs])) == (1, nil), "forced-only never falls back to full subtitles")
}

@Test func eachShowKeepsItsOwnChoice() throws {
    var prefs = TrackPreferences()
    prefs.remember(audio: japanese, in: episode(of: "anime", audio: [englishStereo, japanese]))
    prefs.remember(subtitle: englishSubs, audio: japanese, in: episode(of: "anime", audio: [englishStereo, japanese]))
    prefs.remember(subtitle: nil, audio: englishStereo, in: episode(of: "sitcom"))

    #expect(try pick(prefs, episode(of: "anime", audio: [englishStereo, japanese])) == (3, 4))
    #expect(try pick(prefs, episode(of: "sitcom", audio: [englishStereo, japanese])) == (1, nil))
}

@Test func anAudioChoiceStaysWithItsShow() throws {
    var prefs = TrackPreferences()
    prefs.remember(audio: japanese, in: episode(of: "anime", audio: [englishStereo, japanese]))
    // A film with a Japanese dub still plays its default track.
    let film = try #require(prefs.pick(for: movie(audio: [englishStereo, japanese])))
    #expect(film.audio == 1)
    #expect(film.audioBasis == .source)
}

@Test func globalSubtitleDefaultsDependOnTheAudioLanguage() throws {
    var prefs = TrackPreferences()
    // English subtitles for a French film...
    let frenchFilm = movie(audio: [AudioTrack(index: 1, language: "fre", codec: "ac3", isDefault: true)], subtitles: [englishSubs, frenchSubs])
    prefs.remember(subtitle: englishSubs, audio: frenchFilm.audio[0], in: frenchFilm)
    // ...do not switch subtitles on for an English one.
    #expect(try pick(prefs, movie()) == (1, nil))
    // A new show in French gets them, as a global choice.
    let frenchShow = episode(of: "new-show", audio: [AudioTrack(index: 1, language: "fra", codec: "aac", isDefault: true)])
    let selection = try #require(prefs.pick(for: frenchShow))
    #expect(selection.subtitle == 4)
    #expect(selection.subtitleBasis == .global)
}

@Test func aRememberedLanguageTheFileLacksFallsBackToItsDefaults() throws {
    var prefs = TrackPreferences()
    prefs.remember(audio: japanese, in: episode())
    prefs.remember(subtitle: SubtitleTrack(index: 1, language: "deu", codec: "subrip"), audio: englishStereo, in: episode())
    let selection = try #require(prefs.pick(for: episode(subtitles: [englishSubs, frenchDefaultSubs])))
    #expect(selection.audio == 1)
    #expect(selection.audioBasis == .source)
    #expect(selection.subtitle == 7)
    #expect(selection.subtitleBasis == .source)
}

@Test func aSourceWithoutTrackListsLeavesTheEngineAlone() {
    #expect(TrackPreferences().pick(for: movie(audio: [], subtitles: [])) == nil)
}

@MainActor
@Test func storeSurvivesARelaunch() throws {
    let suite = "TrackPreferencesTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    TrackPreferencesStore(defaults: defaults).update { $0.remember(subtitle: frenchSubs, audio: englishStereo, in: episode()) }
    let relaunched = TrackPreferencesStore(defaults: defaults)
    #expect(try pick(relaunched.preferences, episode()) == (1, 6))
}

@Test func trackLabelsNameLanguageTitleCodecAndChannels() {
    #expect(englishStereo.displayName == "English")
    #expect(englishStereo.displayDetail == "English Stereo · AAC · Stereo")
    #expect(french51.displayName == "French")
    #expect(french51.displayDetail == "French 5.1 · Dolby Digital · 5.1")
    #expect(AudioTrack(index: 4, codec: "truehd", channels: 8).displayName == "Track 4")
    #expect(englishForced.displayDetail == "Signs · ASS · Forced")
    #expect(SubtitleTrack(index: 3, language: "eng", title: "English", codec: "subrip").displayDetail == "SRT")
}
