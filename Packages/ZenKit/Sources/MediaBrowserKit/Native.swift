import Foundation
import ZenCore

/// What Apple's player decodes, in the servers' codec and range names.
enum AppleFormats {
    static let video: Set<String> = ["h264", "hevc"]
    static let audio: Set<String> = ["aac", "ac3", "eac3", "flac", "alac"]
    /// The range types the remux request lists. Jellyfin copies the video only when the file's
    /// type is listed, and writes the Dolby Vision configuration only when `DOVI` is.
    static let ranges = ["SDR", "HDR10", "HDR10Plus", "HLG", "DOVI", "DOVIWithHDR10", "DOVIWithHDR10Plus", "DOVIWithHLG", "DOVIWithSDR"]
    static let fileContainers: Set<String> = ["mp4", "m4v", "mov"]
}

package extension Connection {
    /// How Apple's player opens `source` with nothing re-encoded: the file itself when it is MP4
    /// or MOV, else Jellyfin's HLS fMP4 remux asked to copy the video and the audio. Nil when the
    /// video or every audio track would need re-encoding. Emby gets nil: its remux is unchecked.
    func nativeSource(item: String, source: MediaSourceDTO, playSessionID: String?, file: URL, index: [Int: Int]) -> NativeSource? {
        guard dialect == .jellyfin else { return nil }
        let streams = source.MediaStreams ?? []
        guard let video = streams.first(where: { $0.Type == "Video" }), let codec = video.Codec?.lowercased(),
              AppleFormats.video.contains(codec)
        else { return nil }
        // An unknown range cannot be listed, and listing nothing still copies. Profile 7's
        // enhancement layer and Jellyfin's DOVIInvalid are left to mpv.
        let range = video.VideoRangeType.flatMap { $0 == "Unknown" ? nil : $0 }
        if let range, !AppleFormats.ranges.contains(range) { return nil }

        let audio = streams.filter { $0.Type == "Audio" }
        let playable = audio.filter { AppleFormats.audio.contains($0.Codec?.lowercased() ?? "") }
        guard audio.isEmpty || !playable.isEmpty else { return nil }
        let player = { (stream: MediaStreamDTO) in index[stream.Index] ?? stream.Index }

        if AppleFormats.fileContainers.contains(source.Container?.lowercased() ?? "") {
            let embedded = streams.filter { $0.IsExternal != true }
            return NativeSource(
                delivery: .file,
                variants: audio.isEmpty ? [.init(audioIndex: nil, url: file)] : playable.map { .init(audioIndex: player($0), url: file) },
                audioOptions: embedded.filter { $0.Type == "Audio" }.map(player),
                subtitleOptions: embedded.filter { $0.Type == "Subtitle" && ["mov_text", "tx3g"].contains($0.Codec?.lowercased() ?? "") }.map(player)
            )
        }

        // The remux job's files are keyed by play session, so a second audio track gets a session
        // of its own; otherwise segments already cut with the first track would be served.
        // The stop report ends the job of the session it names, so the default track keeps it.
        let main = playable.first { $0.Index == source.DefaultAudioStreamIndex } ?? playable.first
        func remux(_ audio: MediaStreamDTO?) -> URL {
            var query = [
                "MediaSourceId": source.Id, "DeviceId": device.id,
                "VideoCodec": codec, "SegmentContainer": "mp4",
                "AllowVideoStreamCopy": "true", "AllowAudioStreamCopy": "true", "EnableAutoStreamCopy": "true",
                // Lower-bitrate variants would be transcodes; trickplay tiles are drawn by the app.
                "EnableAdaptiveBitrateStreaming": "false", "EnableTrickplay": "false",
                // Lists every text subtitle as a WebVTT rendition; a burnt-in one would stop the copy.
                "SubtitleMethod": "Hls",
            ]
            if range != nil { query["\(codec)-rangetype"] = AppleFormats.ranges.joined(separator: ",") }
            if let audio {
                query["AudioCodec"] = audio.Codec?.lowercased()
                query["AudioStreamIndex"] = String(audio.Index)
            }
            if let playSessionID {
                query["PlaySessionId"] = switch audio {
                case let audio? where audio.Index != main?.Index: "\(playSessionID)-\(audio.Index)"
                default: playSessionID
                }
            }
            return keyedURL("/Videos/\(item)/master.m3u8", query)
        }
        return NativeSource(
            delivery: .remux,
            variants: audio.isEmpty ? [.init(audioIndex: nil, url: remux(nil))] : playable.map { .init(audioIndex: player($0), url: remux($0)) },
            subtitleOptions: streams.filter { $0.Type == "Subtitle" && Self.isTextSubtitle($0) }.map(player)
        )
    }

    /// Jellyfin's `MediaStream.IsTextSubtitleStream`, which picks the renditions in its master playlist.
    static func isTextSubtitle(_ stream: MediaStreamDTO) -> Bool {
        let codec = (stream.Codec ?? "").lowercased()
        if codec.isEmpty, stream.IsExternal != true { return false }
        if codec.contains("microdvd") { return true }
        return !["pgs", "dvdsub", "vobsub", "dvbsub"].contains { codec.contains($0) } && codec != "sup" && codec != "sub"
    }
}
