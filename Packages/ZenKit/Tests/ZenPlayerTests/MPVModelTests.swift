import Foundation
import Testing
import ZenCore
@testable import ZenPlayer

@Test func stateIsLoadingUntilTheFirstFrame() {
    var p = MPVPlayback(phase: .opening)
    p.pausedForCache = true
    #expect(p.state == .loading)
    #expect(!p.fileIsOpen)
    p.phase = .opened
    #expect(p.state == .loading)
    #expect(p.fileIsOpen)
    p.phase = .loaded
    #expect(p.state == .buffering)
    p.pausedForCache = false
    #expect(p.state == .playing)
}

@Test func pauseWinsOverBufferingAndEndWinsOverPause() {
    var p = MPVPlayback(phase: .loaded, seeking: true)
    #expect(p.state == .buffering)
    p.paused = true
    #expect(p.state == .paused)
    p.eofReached = true
    #expect(p.state == .ended)
    #expect(MPVPlayback(phase: .failed(.playbackFailed("loading failed"))).state == .failed(.playbackFailed("loading failed")))
}

/// Shape of mpv's `track-list` for an MKV with two audio tracks, two embedded subtitles and a sidecar.
private let trackListJSON = """
[{"id":1,"type":"video","src-id":1,"external":false,"selected":true,"ff-index":0,"codec":"h264"},
 {"id":1,"type":"audio","src-id":2,"external":false,"selected":true,"ff-index":1,"codec":"aac","lang":"eng"},
 {"id":2,"type":"audio","src-id":3,"external":false,"selected":false,"ff-index":2,"codec":"ac3","lang":"fre"},
 {"id":1,"type":"sub","src-id":4,"external":false,"selected":false,"ff-index":3,"codec":"subrip"},
 {"id":2,"type":"sub","src-id":5,"external":false,"selected":false,"ff-index":4,"codec":"ass"},
 {"id":3,"type":"sub","external":true,"external-filename":"http://server/sub.ass","selected":true,"ff-index":0,"codec":"ass"}]
"""

@Test func tracksMapToStreamIndexesAndSidecarsByURL() throws {
    let sidecar = SubtitleTrack(index: 7, codec: "ass", externalURL: URL(string: "http://server/sub.ass"))
    let list = try MPVTrackList(json: trackListJSON, sidecars: [sidecar])
    #expect(list.selectedIndex(.audio) == 1)
    #expect(list.selectedIndex(.sub) == 7)
    #expect(list.mpvID(forStream: 2, .audio) == 2)
    #expect(list.mpvID(forStream: 4, .sub) == 2)
    #expect(list.mpvID(forStream: 7, .sub) == 3)
    #expect(list.mpvID(forStream: 0, .sub) == nil)
    #expect(list.mpvID(forStream: 9, .audio) == nil)
}

@Test func statsParseMPVPropertyStrings() {
    let props = MPVProperties(values: [
        "video-params/w": "3840", "video-params/h": "2160", "video-params/primaries": "bt.2020",
        "video-params/gamma": "pq", "current-tracks/video/codec": "hevc", "hwdec-current": "videotoolbox",
        "container-fps": "23.976024", "frame-drop-count": "2", "video-bitrate": "41234567.000000",
        "cache-speed": "5242880", "demuxer-cache-duration": "12.500000",
        "demuxer-cache-state": #"{"seekable-ranges":[{"start":0.0,"end":8.0},{"start":60.0,"end":95.5}],"eof-cached":false}"#,
    ])
    let s = props.stats
    #expect(s.resolution == .init(width: 3840, height: 2160))
    #expect(s.hardwareDecoder == "videotoolbox")
    #expect(s.droppedFrames == 2)
    #expect(s.videoBitrate == 41_234_567)
    #expect(s.networkSpeed == 5_242_880)
    #expect(s.colorSpace == .init(primaries: "bt.2020", transfer: "pq"))
    #expect(s.dynamicRange == .hdr10)
    #expect(props.bufferedRange(at: 70) == 60...95.5)
    #expect(props.bufferedRange(at: 30) == nil)
    #expect(props.videoTrack == VideoTrack(codec: "hevc", width: 3840, height: 2160, frameRate: 23.976024, range: .hdr10))
}

@Test func softwareDecodeAndDolbyVisionAreReported() {
    let props = MPVProperties(values: [
        "hwdec-current": "no", "video-params/gamma": "pq", "current-tracks/video/dolby-vision-profile": "8",
    ])
    #expect(props.stats.hardwareDecoder == nil)
    #expect(props.stats.dynamicRange == .dolbyVision(profile: 8, compatibleWith: nil))
}
