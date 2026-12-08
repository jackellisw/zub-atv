# Native Dolby Vision evidence

Checked on 2026-12-08 against three Jellyfin servers:

- The local test server `zen-jellyfin`, Jellyfin 12.4.0 (`scripts/test-server/up.sh`).
- The local Dolby Vision server `zen-jellyfin-dv`, Jellyfin 12.4.0, with the opt-in test files from `ZEN_DOLBY_VISION=1 scripts/test-server/make-media.sh` and `scripts/test-server/dv-up.sh`.
- The owner's server, Jellyfin 12.3.0, through GET requests, PlaybackInfo, and for three titles one master playlist, one media playlist and two media segments each.

Tokens, the owner's host and the owner's titles are left out. Query strings are shortened with `…`. Each item is marked measured or inferred.

## The request the app sends

For a Matroska file, `Connection.nativeSource` in `Packages/ZenKit/Sources/MediaBrowserKit/Native.swift` builds one master playlist URL per audio track that AVPlayer decodes. For HDR Demo the app requests:

	GET /Videos/{item}/master.m3u8?MediaSourceId={msid}&PlaySessionId={psid}&DeviceId={device}&ApiKey={token}
	  &VideoCodec=hevc&AudioCodec=eac3&AudioStreamIndex=1&SegmentContainer=mp4
	  &AllowVideoStreamCopy=true&AllowAudioStreamCopy=true&EnableAutoStreamCopy=true
	  &EnableAdaptiveBitrateStreaming=false&EnableTrickplay=false&SubtitleMethod=Hls
	  &hevc-rangetype=SDR,HDR10,HDR10Plus,HLG,DOVI,DOVIWithHDR10,DOVIWithHDR10Plus,DOVIWithHLG,DOVIWithSDR

The codecs are the file's own, and no bitrate, size, channel or burn-in limit is sent, so Jellyfin's `CanStreamCopyVideo` and `CanStreamCopyAudio` both pass. `NativeSourceTests.mkvRemuxAsksForStreamCopyAndNothingElse` asserts the exact query. Two parameters are required for Dolby Vision (measured in the v12.4 source):

- The range list must contain the literal `DOVI`, even for profile 8. Otherwise Jellyfin copies the video without `-strict -2`, and ffmpeg drops the Dolby Vision configuration box (`DynamicHlsController.GetVideoArguments`, "clientSupportsDoVi").
- `EnableAdaptiveBitrateStreaming=false`, because its extra variants are encodes.

## Jellyfin adds a variant that re-encodes

Jellyfin appends an H.264 SDR variant with `AllowVideoStreamCopy=false` to every HDR master playlist, at the same bandwidth (measured, `DynamicHlsHelper` v12.4, "Provide H.264 SDR entrance"). No request parameter turns it off. On a display that AVPlayer judges SDR, AVPlayer would pick that variant and the server would encode.

For profile 5, Jellyfin also lists the stream-copy variant twice at one URI: first as `dvh1.05.06`, then as `hvc1.2.4.L150.B0` (measured).

`MasterPlaylistLoader` fetches the master through a custom URL scheme. `CopyOnlyMaster.trim` then drops every `AllowVideoStreamCopy=false` variant and every repeated URI, and makes all URIs absolute. AVPlayer sees only stream-copy variants. `CopyOnlyMasterTests` checks the trim against the profile 5 master.

## Local Dolby Vision 8.1 test file

**Source file (measured).** `ffprobe` on `Dolby Vision Demo (2022).mkv`:

	codec_name=hevc profile=Main 10 color_transfer=smpte2084
	dv_profile=8 rpu_present_flag=1 dv_bl_signal_compatibility_id=1

**Jellyfin (measured).** PlaybackInfo reports `VideoRangeType=DOVIWithHDR10`, `DvProfile=8`, `DvLevel=6` and `DvBlSignalCompatibilityId=1`. The app maps the stream to `.dolbyVision(profile: 8, compatibleWith: .hdr10)`, and the engine rule picks native with the E-AC-3 track. `NativeSourceTests.dolbyVisionFromJellyfinPlaysNatively` runs this against the recorded response in `Packages/ZenKit/Tests/JellyfinKitTests/Fixtures/playback_info_dolby_vision.json`.

**Master playlist (measured).** Before the trim:

	#EXT-X-STREAM-INF:BANDWIDTH=640000,AVERAGE-BANDWIDTH=640000,VIDEO-RANGE=PQ,CODECS="hvc1.2.4.L150.B0,ec-3",SUPPLEMENTAL-CODECS="dvh1.08.06/db1p",RESOLUTION=3840x2160,FRAME-RATE=24,SUBTITLES="subs"
	main.m3u8?…VideoCodec=hevc&AudioCodec=copy…AllowVideoStreamCopy=true…
	#EXT-X-STREAM-INF:BANDWIDTH=640000,AVERAGE-BANDWIDTH=640000,VIDEO-RANGE=SDR,CODECS="avc1.424029,ec-3",RESOLUTION=3840x2160,FRAME-RATE=24,SUBTITLES="subs"
	main.m3u8?…VideoCodec=h264&AudioCodec=copy…AllowVideoStreamCopy=false…

After the trim, only the first variant remains. It signals Dolby Vision 8.1 the way Apple's HLS authoring specification asks: an HDR10 `hvc1` base with `SUPPLEMENTAL-CODECS="dvh1.08.06/db1p"` and `VIDEO-RANGE=PQ`.

**Server job (measured).** The server log `FFmpeg.Remux-…log` shows a copy of both streams, with the Dolby Vision tag:

	-map 0:0 -map 0:1 -map -0:s -codec:v:0 copy -tag:v:0 hvc1 -strict -2 -bsf:v hevc_mp4toannexb -start_at_zero -codec:a:0 copy

**Init segment (measured).** The sample entry is `hvc1` with `hvcC`, `colr` (nclx 9/16/9) and `dvvC` boxes. `dvvC` holds profile 8, level 6, RPU present, no enhancement layer, base layer present and compatibility ID 1. The first media segment holds 141 frames with 141 RPUs.

**AVPlayer in the simulator (measured).** With `-ZenEngine native`, the app plays the file through the remux. The format description of the track AVPlayer decodes carries the `dvvC` box, and the overlay reads `Range  Dolby Vision 8 · bt.2020 / pq` (`docs/screenshots/native-engine/dolby-vision-8-native-remux.png`). The simulator shows the HDR10 base layer. It cannot show Dolby Vision.

## Local Dolby Vision 5 test file

**Master playlist (measured).** The master holds a `dvh1.05.06` copy variant, an `hvc1.2.4.L150.B0` copy at the same URI, and the H.264 encode. After the trim, only the `dvh1` variant remains.

**Server job and init segment (measured).** The job runs `-codec:v:0 copy -tag:v:0 dvh1 -strict -2`. The init segment has a `dvh1` sample entry with a `dvcC` box: profile 5, level 6, compatibility ID 0.

**AVPlayer in the simulator (measured).** AVPlayer fails with "Cannot Decode" (AVFoundation -11833, CoreMedia -12906), because the simulator has no Dolby Vision decoder. The switching engine hands the source to mpv at 0 s, and mpv shows its first frame 1.4 s later (`docs/screenshots/native-engine/dolby-vision-5-fallback-mpv.png`, `native.log`).

## Simulator runs on the shared test server

`docs/screenshots/native-engine/native.log` holds the session logs (measured):

| Title | Native form | First frame | Seek | Decoded |
|---|---|---|---|---|
| Plain MP4 | the file | 234 ms | 88 ms to 40 s | H.264 SDR, AAC |
| HDR Demo | HLS remux | 373 ms | 170 ms to 30 s | HEVC 3840x2160 HDR10, E-AC-3 |
| Dolby Vision Demo | HLS remux | 332 ms | none | HEVC 3840x2160 Dolby Vision 8, E-AC-3 |
| Dolby Vision P5 Demo | HLS remux | fell back to mpv | none | none in AVPlayer |

Every server job that these runs started is logged as `FFmpeg.Remux-…` with `-codec:v:0 copy` and `-codec:a:0 copy`. The test server has no `FFmpeg.Transcode-…` log from 2026-12-08 (measured, `ls scripts/test-server/config/log`).

The simulator sets two limits on the remux, and the forced engine flag works around both. Rule-chosen playback does not have these limits on the device (inferred):

- AVPlayer refuses an HDR variant on the simulator's display with AVFoundation -11868 ("no compatible alternate for the display").
- AVPlayer refuses HEVC behind any master playlist with CoreMedia -12927, even a master with only `BANDWIDTH` and the URI. The same HEVC media playlist plays when it is opened directly. The Test Pattern master, which is H.264, plays.

With `-ZenEngine native`, `MasterPlaylistLoader` therefore redirects to the copy variant's media playlist. Rule-chosen playback always opens the trimmed master, which carries the Dolby Vision signalling.

## Owner's server

**Library (measured).** The server has 425 movies and 10,873 episodes. 2,672 of them have Dolby Vision: 209 movies and 2,463 episodes across 148 series. Every one is HEVC. 2,652 are MKV and 20 are MP4.

| Range type | Profile and compatibility ID | Titles |
|---|---|---|
| DOVIWithHDR10 | 8.1 | 1,557 |
| DOVIWithHDR10Plus | 8.1 | 937 |
| DOVIWithEL | 7.6 | 96 |
| DOVIWithELHDR10Plus | 7.6 | 43 |
| DOVIInvalid | 8, compatibility ID 6 | 31 |
| DOVI | 5 | 8 |

**What the native rule accepts (measured).** These counts assume a display that is eligible for HDR. The rule accepts 2,368 of 2,672 titles (88.6%) with subtitles off. With each file's default subtitle, it accepts 2,352 (88.0%). The rest go to mpv for these reasons, with subtitles off:

- 170 for the video: profile 7 with an enhancement layer (139) and DOVIInvalid (31).
- 155 for the audio: a default DTS track with no AC-3 or E-AC-3 track in the same language. 21 of these also fail on the video. No TrueHD file fails, because every TrueHD file has a Dolby track to copy instead. 182 titles play with such a substitute.
With each file's default subtitle on, 66 titles also fail on the subtitle, and all 66 subtitles are PGS. Only 16 of those 66 pass the video and audio checks, which is the 2,368 to 2,352 drop.

**Remux signalling (measured).** All three probed titles carry Dolby Vision through the copy remux:

| Title | Source | Stream-copy variants | Init segment |
|---|---|---|---|
| A, movie | 8.1, MKV, E-AC-3 Atmos | `CODECS="hvc1.2.4.L150.B0,ec-3"`, `SUPPLEMENTAL-CODECS="dvh1.08.06/db1p"`, `VIDEO-RANGE=PQ`, `FRAME-RATE=24` | `hvc1`, `dvvC` 8 / level 6 / RPU / compatibility ID 1 |
| B, episode | 5, MKV, E-AC-3 | `CODECS="dvh1.05.06,ec-3"`, `VIDEO-RANGE=PQ`, then the same URI as `hvc1.2.4.L150.B0` | `dvh1`, `dvcC` 5 / level 6 / RPU / compatibility ID 0 |
| C, movie | 8.1 with HDR10+, MKV, TrueHD replaced by AC-3 | `CODECS="hvc1.2.4.L153.B0,ac-3"`, `SUPPLEMENTAL-CODECS="dvh1.08.06/db1p"`, `VIDEO-RANGE=PQ` | `hvc1`, `dvvC` 8 / level 6 / RPU / compatibility ID 1 |

The first frames of all three titles carry Dolby Vision RPU data. Each master also lists the H.264 `AllowVideoStreamCopy=false` variant, which the app removes. Jellyfin rewrites `AudioCodec` to `copy` in every variant URI. The subtitle renditions list only the text subtitles, in server order. Title C skips its PGS streams 4 and 7. The app's subtitle index mapping relies on that order.

## Server quirks to watch on the device

Each quirk is measured on the server. Its effect on the Apple TV is inferred.

- **Bandwidth.** Every variant claims `BANDWIDTH=640000`. Title A's first segment runs at about 4.2 Mb/s, and the HDR Demo remux at 10 Mb/s. AVPlayer logs "Segment exceeds specified bandwidth for variant" (CoreMedia -12318) and keeps playing in the simulator.
- **Segment length.** Title A's media playlist says segment 0 lasts 6.0 s, but the segment runs 11.9 s, because the next keyframe after 6 s is past 11.9 s. Seeks and stall recovery could land off target.
- **Frame rate.** Title A is 24000/1001, but its master says `FRAME-RATE=24`. The app asks the TV for the asset's display criteria, so the TV may switch to 24 Hz for 23.976 fps content.
- **Codec tier.** The `hvcC` boxes of titles B and C set the high tier, but their codec strings say `L150` and `L153`, which name the main tier.

## What only the Apple TV can show

- That the TV switches to Dolby Vision mode and shows Dolby Vision for 8.1 and 5. The simulator decodes 8.1 as HDR10 and cannot decode 5.
- That AVPlayer takes the trimmed master on an HDR display. In the simulator only the media playlist plays.
- That `AVPlayer.eligibleForHDRPlayback` is true on the owner's TV, so the rule picks native without the debug flag.
- That the display criteria from the asset match the content's frame rate, and how the server quirks above affect seeking.
- Start time, seek time and network use on the owner's network for remuxes of 40 to 80 Mb/s.

To rerun the simulator checks, build with `scripts/check.sh`, then run:

	scripts/player-smoke.sh <out> "item:HDR Demo" -ZenEngine native -ZenShowStats YES -ZenPlaySeeks 30
	ZEN_ENV=scripts/test-server/dv-state/.env scripts/player-smoke.sh <out> "item:Dolby Vision Demo" -ZenEngine native -ZenShowStats YES
