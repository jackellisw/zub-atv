# Player research

Checked on 2026-12-07 against tvOS 27, Xcode 27.2 and Swift 6.4. Bracketed tags such as [S3] point to the source list at the end. A claim marked UNCONFIRMED had no primary source or device test behind it.

## Read this first

- The MPVKit maintainer now calls MPVKit "only suitable for learning `libmpv`" and points production users to AetherEngine. The README change landed on 2026-10-09 [S1][S2].
- AetherEngine is an LGPL-3.0 engine with an App Store exception. It uses FFmpeg to demux and VideoToolbox to decode, then presents through AVPlayer. It claims native Dolby Vision (profiles 5, 8.1, 8.4, and 7 converted to 8.1), E-AC-3 Atmos passthrough, ASS and PGS subtitles, and a real HDMI mode switch, all from one engine [S3][S4]. It needs tvOS 18 and Swift 6.4. The latest tag is `7.79.1`, released 2026-12-07 [S3]. Jellyfin clients that use it include Sodalite and Moonfin [S3].
- Its claims are the author's own. Its benchmark measured libmpv at more than 20 times its GPU power on the same Matroska file [S5]. Nobody has tested it on this project's Apple TV.
- Two catches apply. AetherEngine hands ASS to the host as cues, so full ASS typesetting needs a libass overlay you write yourself [S4]. Its AV1 path shows a black picture on tvOS 27.0 [S4].
- Recommendation: prototype AetherEngine and MPVKit side by side before you build the player module. If AetherEngine passes, the "mpv plus a native Dolby Vision path" plan in the brief becomes one engine. The rest of this file assumes the brief's plan.

## 1. MPVKit

### Release and package facts

| Fact | Value | Source |
|---|---|---|
| Latest tag | `1.1.0-n9.0.2`, released 2026-10-07. It bundles mpv v0.41.0, FFmpeg n9.0.2, libplacebo v7.360.1 and MoltenVK v1.4.2 | [S6] |
| Previous tag | `1.0.0`, released 2026-07-25. From this tag on, version numbers no longer track mpv versions | [S6] |
| Pending | mpv v0.42.0 shipped on 2026-11-05. MPVKit's bump to it, issue #89, is still open | [S7][S8] |
| SPM URL | `https://github.com/mpvkit/MPVKit.git` | [S1] |
| Products | `MPVKit` is LGPL-3.0. `MPVKit-GPL` is GPL-3.0 and adds samba (libsmbclient) | [S1][S9] |
| Minimum OS | `.tvOS(.v15)`, raised in 1.0.0 (PR #80). `swift-tools-version:5.9` | [S9][S6] |
| tvOS support | Yes. The repo has a tvOS demo at `Demo/Demo-tvOS`, and CI builds tvOS (PR #69) | [S10][S6] |
| Bundled libraries | libass, libplacebo, libdovi, MoltenVK, shaderc, dav1d, libbluray and uchardet. LuaJIT is macOS only | [S9] |
| Audio output | 1.0.0 enabled mpv's `avfoundation` audio output (`AVSampleBufferAudioRenderer`) on iOS and tvOS (PR #73). Upstream mpv documents it as macOS only | [S11][S12] |

The import is `import Libmpv`. The tvOS demo files under `Player/Metal/` use it [S10].

### Render path that works on tvOS today

Use `vo=gpu-next` with `gpu-api=vulkan` and `gpu-context=moltenvk`. Pass a `CAMetalLayer` as `wid`, as an `Int64` that holds the layer's pointer. MPVKit's tvOS demo uses this path [S10], and so does NuvioTVOS, a shipping open-source tvOS app with GPL-3.0 source [S13].

- The other path is the OpenGL ES render API: `vo=libmpv` with `MPV_RENDER_API_TYPE_OPENGL` and `GLKView`. It is still in the demo. Do not use it. The maintainer says OpenGL ES on iOS and tvOS cannot play 10-bit video and will not get a fix (issue #42) [S14].
- Subclass `CAMetalLayer` and ignore `drawableSize` writes of 1x1. MoltenVK sets 1x1 to force a presentation to finish, which causes flicker and can leave the layer at 1x1 (mpv PR #13651) [S10].
- Turn off Metal API Validation in the scheme. Without that, HDR playback crashes under the debugger (MoltenVK issue #2226) [S10].

### Minimal Swift integration

This sketch condenses the tvOS demo `MPVMetalViewController.swift` [S10] and NuvioTVOS `MPVPlaybackController.swift` [S13]. Error handling and Swift 6 isolation are left to the implementation. The mpv handle is not `Sendable`, so keep every `mpv_*` call on one serial queue.

```swift
import UIKit
import Libmpv

final class MetalLayer: CAMetalLayer {
	override var drawableSize: CGSize {
		get { super.drawableSize }
		set { if Int(newValue.width) > 1 && Int(newValue.height) > 1 { super.drawableSize = newValue } }
	}
}

final class MPVViewController: UIViewController {
	let metalLayer = MetalLayer()
	var mpv: OpaquePointer?
	let queue = DispatchQueue(label: "mpv", qos: .userInitiated)

	override func viewDidLoad() {
		super.viewDidLoad()
		metalLayer.frame = view.bounds
		metalLayer.contentsScale = UIScreen.main.nativeScale
		metalLayer.framebufferOnly = true
		metalLayer.backgroundColor = UIColor.black.cgColor
		view.layer.addSublayer(metalLayer)

		mpv = mpv_create()
		var wid = Int64(bitPattern: UInt64(UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque())))
		mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &wid)
		set("vo", "gpu-next"); set("gpu-api", "vulkan"); set("gpu-context", "moltenvk")
		set("hwdec", "videotoolbox")
		set("ao", "avfoundation")
		set("target-colorspace-hint", "yes")   // set before mpv_initialize. It cannot change at runtime
		// ...the options from the table below...
		mpv_initialize(mpv)
		mpv_observe_property(mpv, 0, "paused-for-cache", MPV_FORMAT_FLAG)
		mpv_set_wakeup_callback(mpv, { ctx in
			Unmanaged<MPVViewController>.fromOpaque(ctx!).takeUnretainedValue().drainEvents()
		}, Unmanaged.passUnretained(self).toOpaque())
	}

	override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); metalLayer.frame = view.bounds }

	func load(_ url: URL) { command(["loadfile", url.absoluteString, "replace"]) }

	func drainEvents() {
		queue.async { [self] in
			while let mpv, let ev = mpv_wait_event(mpv, 0), ev.pointee.event_id != MPV_EVENT_NONE {
				// MPV_EVENT_PROPERTY_CHANGE, MPV_EVENT_VIDEO_RECONFIG, MPV_EVENT_END_FILE, MPV_EVENT_SHUTDOWN
			}
		}
	}

	private func set(_ k: String, _ v: String) { mpv_set_option_string(mpv, k, v) }
	private func command(_ args: [String]) {
		var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) } + [nil]
		defer { cargs.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
		mpv_command(mpv, &cargs)
	}
}
```

When the app goes to the background, set `vid=no`, and set `vid=auto` when it returns. Without that, Vulkan freezes the picture while audio keeps playing (MPVKit issue #4, still open, and the demo's `enterBackground`) [S15][S10].

### mpv options that matter on Apple TV

All option names below exist in the mpv v0.41.0 manual [S16]. The value column shows what MPVKit's demo [S10] or NuvioTVOS [S13] sets.

| Option | Value | Why |
|---|---|---|
| `hwdec` | `videotoolbox` | Hardware HEVC, H.264 and VP9 decode. Read `hwdec-current` to confirm it took effect |
| `ao` | `avfoundation` | The default `audiounit` output gives silence on HDMI routes that report 32 channels on tvOS 26. `avfoundation` fixed it on Apple TV 4K 2nd and 3rd generation (PR #73) [S11] |
| `audio-channels` | `auto-safe` | Uses the route's channel layout. TrueHD and DTS-HD decode to multichannel PCM up to the route's 7.1 [S13][S16] |
| `audio-format` | `float` | NuvioTVOS sets this for `AVSampleBufferAudioRenderer` [S13] |
| `target-colorspace-hint` | `yes` | HDR output colorspace on the swapchain. Set it before `mpv_initialize` [S10]. The manual lists support only for Wayland, D3D11 and winvk [S16]. On tvOS it works only together with `AVDisplayManager`, which section 3 covers [S13] |
| `target-prim`, `target-trc` | `bt.2020` with `pq` or `hlg` for HDR, `auto` for SDR | NuvioTVOS sets these after it requests the display mode [S13] |
| `tone-mapping`, `hdr-compute-peak` | `auto`, then `yes` or `no` | Only matters when the output is SDR [S13] |
| `cache` | `yes` | Forces the demuxer cache for HTTP sources |
| `demuxer-max-bytes`, `demuxer-max-back-bytes` | `32MiB`, `16MiB` | NuvioTVOS bounds RAM this way. tvOS kills apps that use too much memory [S13] |
| `demuxer-readahead-secs`, `cache-secs` | `120` | NuvioTVOS uses these values [S13] |
| `cache-on-disk`, `demuxer-cache-dir` | `yes`, a folder under Caches | Optional disk cache. Fall back to `no` if the option fails [S13] |
| `cache-pause-initial` | `no`, the default | Start as soon as possible. Set `yes` with `cache-pause-wait` if streams underrun on start [S16] |
| `hr-seek` | `no` | Seeks to the keyframe, which is faster for scrubbing. Use `absolute` for exact seeks [S13][S16] |
| `demuxer-seekable-cache` | `yes` | Seeks inside the cache without a new HTTP request [S13] |
| `demuxer-mkv-subtitle-preroll` | `yes`, with `-secs=2` | Subtitles show right after a seek in MKV [S13] |
| `http-header-fields` | `Authorization: MediaBrowser Token="..."` | Sends Jellyfin auth without putting the token in the URL [S16] |
| `network-timeout` | for example `15` | Reported failure on a dead server [S16] |
| `sub-ass-override` | `no` or `scale` | Keeps ASS styling. libass renders ASS and SSA [S9] |
| `sub-use-margins`, `sub-ass-force-margins` | `yes` | NuvioTVOS sets these [S13] |
| `video-sync` | `display-resample` | The maintainer's answer to 25 fps stutter on tvOS (issue #29) [S17] |
| `keep-open` | `yes` | Keeps the last frame at end of file for an "up next" screen [S13] |

mpv renders PGS bitmaps itself, and the MPVKit demo plays a test file with PGS subtitles [S10].

### Known problems

- The "renderer not production ready" claim in the brief comes from `karelrooted/MPVKit`. Its README says "MPVKit is a WIP (vo=gpu-next is not production ready)". That repo is a separate project, last pushed 2023-12-24, on mpv 0.37 [S18]. It does not describe `mpvkit/MPVKit` today.
- The `mpvkit/MPVKit` README still says Metal support exists only as a patch (mpv PR #7857) and is not officially supported [S1].
- An HDMI mode switch while Vulkan presents into the layer crashes MoltenVK. NuvioTVOS sets `vid=no`, requests the switch, waits for `AVDisplayManagerModeSwitchEnd`, and then sets `vid=auto` [S13].
- mpv cannot output Dolby Vision over HDMI. libplacebo applies the RPU through libdovi and outputs PQ, so the TV shows HDR10. NuvioTVOS labels this "Dolby Vision profile N → HDR10/PQ (not native DV)" [S13]. This confirms the brief's claim.
- tvOS 26.4 added "Continuous Audio Connection". With it on, the start of HLS audio can be lost (issue #67, open). The suggested workarounds, `audio-stream-silence` and `audio-wait-open`, are UNCONFIRMED [S19].

## 2. Playback stats from libmpv

Read these with `mpv_get_property` on a timer, about once per second, or observe them. Each name and meaning comes from the mpv v0.41.0 manual [S20]. NuvioTVOS's stats overlay reads the same set [S13].

| Overlay field | Property | Type and notes |
|---|---|---|
| Dropped frames (output) | `frame-drop-count` | Frames dropped by the video output |
| Dropped frames (decoder) | `decoder-frame-drop-count` | Frames dropped because video fell behind audio |
| Late frames | `vo-delayed-frame-count`, `mistimed-frame-count` | Only meaningful in display-sync modes |
| A/V sync | `avsync`, `total-avsync-change` | Seconds |
| Decoder | `hwdec-current` | `videotoolbox`, or `no` for software decode |
| Video codec | `current-tracks/video/codec`, `current-tracks/video/decoder-desc` | String. mpv v0.41 has no `video-codec` property |
| Video params | `video-params/w`, `/h`, `/pixelformat`, `/hw-pixelformat`, `/primaries`, `/gamma`, `/max-cll`, `/max-fall`, `/max-luma` | `gamma` reads `pq` or `hlg` for HDR. `sig-peak` is deprecated, and the demo still uses it |
| Output params | `video-out-params/...` | Same fields after filters |
| Dolby Vision | `current-tracks/video/dolby-vision-profile`, `-level` | Int64. Zero or missing when the video is not Dolby Vision |
| Frame rate | `container-fps`, `estimated-vf-fps`, `display-fps`, `estimated-display-fps` | Double |
| Bitrate | `video-bitrate`, `audio-bitrate` | Bits per second, measured on packets. Video updates once per keyframe |
| Audio | `current-tracks/audio/codec`, `current-tracks/audio/codec-profile`, `audio-params/channel-count`, `audio-params/samplerate`, `audio-out-params/...`, `current-ao` | `codec-profile` shows Atmos or DTS:X variants |
| Network speed | `cache-speed` | Int64 bytes per second over a 1-second window. Same value as `demuxer-cache-state/raw-input-rate` |
| Buffer ahead | `demuxer-cache-duration` | Seconds. The manual calls it "very unreliable" |
| Buffer end | `demuxer-cache-time` | Timestamp |
| Cache detail | `demuxer-cache-state` | Read as `MPV_FORMAT_NODE`. It holds `seekable-ranges` (each with `start` and `end`), `fw-bytes`, `file-cache-bytes`, `cache-end`, `reader-pts`, `raw-input-rate`, `bof-cached` and `eof-cached` |
| Buffering | `paused-for-cache`, `cache-buffering-state` | Flag, and a percentage |
| Network source | `demuxer-via-network` | Flag |

## 3. Frame-rate and dynamic-range matching

The public API is listed below. All of it is tvOS only, plus visionOS [S21].

| API | Signature | Available from |
|---|---|---|
| `UIWindow.avDisplayManager` | `var avDisplayManager: AVDisplayManager { get }` | tvOS 11.2 |
| `AVDisplayManager.preferredDisplayCriteria` | `@NSCopying var preferredDisplayCriteria: AVDisplayCriteria? { get set }` | tvOS 11.2 |
| `AVDisplayCriteria.init` | `init(refreshRate: Float, formatDescription: CMFormatDescription)` | tvOS 17.0 |
| `AVDisplayManager.isDisplayCriteriaMatchingEnabled` | `var isDisplayCriteriaMatchingEnabled: Bool { get }` | tvOS 11.3. It mirrors Settings > Video and Audio > Match Content |
| `AVDisplayManager.isDisplayModeSwitchInProgress` | `var isDisplayModeSwitchInProgress: Bool { get }` | tvOS 11.2 |
| Mode-switch notifications | `.AVDisplayManagerModeSwitchStart`, `.AVDisplayManagerModeSwitchEnd` | NuvioTVOS uses both [S13] |
| `AVAsset` criteria, native path | `try await asset.load(.preferredDisplayCriteria)` | tvOS 15. The synchronous `preferredDisplayCriteria` is deprecated since tvOS 16 |

- A Metal layer never triggers the HDMI switch by itself. You must request it [S13].
- The display manager follows the criteria only when the user's Match Content settings allow it [S21].
- Restore the defaults by setting `preferredDisplayCriteria = nil`. Apple: "Set this property to nil to allow the system to guide you to a display mode that's suitable for a wide range of video and nonvideo content" [S21]. Do this when the player closes and before the next file if its criteria differ.
- Set the criteria for SDR content too, so that 23.976 fps SDR does not judder at 60 Hz [S13].
- Without a reference to an AVKit class, the linker drops AVKit, and `-[UIWindow avDisplayManager]` crashes with "unrecognized selector" on device. Keep `let _: AnyClass = AVDisplayManager.self` somewhere [S13].
- `AVDisplayManager` is missing from the Simulator SDK. Wrap the code in `#if !targetEnvironment(simulator)` [S13].

This sketch condenses NuvioTVOS [S13]. Take the codec, width, height, fps and transfer from mpv's `video-params` and `container-fps` after `MPV_EVENT_VIDEO_RECONFIG`.

```swift
import AVKit
import CoreMedia

@MainActor
func requestDisplayMode(window: UIWindow, codec: CMVideoCodecType, width: Int32, height: Int32, fps: Float, hdr: CFString?) {
	// hdr: kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ, ..._ITU_R_2100_HLG, or nil for SDR
	let ext: [CFString: Any] = hdr.map { [
		kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_2020,
		kCMFormatDescriptionExtension_TransferFunction: $0,
		kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_2020,
	] } ?? [
		kCMFormatDescriptionExtension_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
		kCMFormatDescriptionExtension_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
		kCMFormatDescriptionExtension_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
	]
	var fd: CMVideoFormatDescription?
	guard CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: codec, width: width, height: height,
		extensions: ext as CFDictionary, formatDescriptionOut: &fd) == noErr, let fd else { return }
	// mpv: set vid=no first, then set vid=auto after .AVDisplayManagerModeSwitchEnd
	window.avDisplayManager.preferredDisplayCriteria = AVDisplayCriteria(refreshRate: fps, formatDescription: fd)
}

@MainActor
func restoreDisplayMode(window: UIWindow) { window.avDisplayManager.preferredDisplayCriteria = nil }
```

NuvioTVOS also times out a switch that never settles, and it skips a new request when the next episode has the same criteria [S13].

## 4. Native path for Dolby Vision

Built in step 2. [native-dv-evidence.md](native-dv-evidence.md) checks this section against live servers. It adds three facts. Jellyfin appends an H.264 encode variant to every HDR master playlist, so the app strips that variant. The range list must name `DOVI` for any Dolby Vision profile. The simulator refuses HEVC behind a master playlist.

### What AVPlayer plays on tvOS

| Item | Native support | Source |
|---|---|---|
| Containers | MP4, MOV and HLS. HLS with HEVC must use fMP4 segments. AVPlayer does not open Matroska | [S22][S5] |
| Dolby Vision 5 | Yes. It is the profile the HLS spec requires for Dolby Vision variants, and the codec tag is `dvh1` | [S22] |
| Dolby Vision 8.1 and 8.4 | Yes, as an HDR10 or HLG base layer with Dolby Vision signalled through `SUPPLEMENTAL-CODECS` (`db1p` or `db4h`). The spec lists 8.1 and 8.4 only as backward-compatible supplemental codecs | [S22][S4] |
| Dolby Vision 7 | No Apple decoder. Apple's spec never mentions profile 7. To play it natively, an app must convert the RPU to 8.1 and drop the enhancement layer, or compose both layers itself, as AetherEngine does | [S22][S4] |
| Dolby Vision 10 (AV1) | Listed for iOS. Apple TV has hardware AV1 only on the A19 model, and AetherEngine reports a black picture on tvOS 27.0. Skip it | [S22][S4] |
| Audio decode | AAC-LC, HE-AAC, xHE-AAC, ALAC, FLAC, AC-3, E-AC-3 and E-AC-3 JOC (Atmos, `CHANNELS="16/JOC"`), plus APAC | [S22] |
| Audio not supported | TrueHD and DTS in every form. Swiftfin's AVPlayer profile lists only AAC, AC-3, ALAC, E-AC-3 and FLAC | [S23][S5] |
| HDR eligibility | `AVPlayer.eligibleForHDRPlayback`. `availableHDRModes`, the old Dolby Vision display check, has been deprecated since tvOS 26 with "Use eligibleForHDRPlayback instead". No public check for a Dolby Vision display remains. Whether the deprecated call still returns correct values is UNCONFIRMED | [S21] |

### Jellyfin remux to HLS fMP4 with stream copy

Yes, Jellyfin can do this. It copies the video stream into fMP4 HLS and keeps Dolby Vision when the request opts in. The code paths below were read at tags `v10.10.7`, `v10.11.11` and `v12.4`. The current server release is v12.4 (2026-10-26), and the 10.11 line ended at v10.11.11 (2026-06-06) [S24].

- **Routes.** `GET /Videos/{itemId}/master.m3u8` returns the variant list. `GET /Videos/{itemId}/main.m3u8` is the media playlist it points to. `mediaSourceId` is required on `master.m3u8` [S25].
- **Copy flags.** `AllowVideoStreamCopy`, `AllowAudioStreamCopy` and `EnableAutoStreamCopy` all default to `true` [S25][S26]. Video is copied only when `VideoCodec` lists the source codec and every other limit in the request passes (`CanStreamCopyVideo`) [S27]. The first codec in `VideoCodec` becomes the target when the server has to transcode [S28].
- **Audio.** Audio is copied when `AudioCodec` contains the source codec and no channel, bitrate or sample-rate limit fails [S27]. Otherwise the server encodes to the first listed codec it can encode, so put `eac3` first [S28].
- **Range types.** These are not a named parameter. Any query key that starts with a lowercase letter becomes a stream option (`ParseStreamOptions`), and the server reads `{codec}-rangetype` from it, for example `hevc-rangetype` [S28][S29].
- **Range type values.** The values are `SDR`, `HDR10`, `HDR10Plus`, `HLG`, `DOVI`, `DOVIWithHDR10`, `DOVIWithHLG`, `DOVIWithSDR`, `DOVIWithEL`, `DOVIWithHDR10Plus`, `DOVIWithELHDR10Plus` and `DOVIInvalid`. 10.10 lacks the `EL`, `ELHDR10Plus` and `Invalid` values [S30].
- **Server mapping.** Profile 5 maps to `DOVI`. Profile 8 maps by base-layer compatibility ID, with 1 to `DOVIWithHDR10`, 4 to `DOVIWithHLG` and 2 to `DOVIWithSDR`. Profile 7 maps to `DOVIWithEL` [S31].
- **Dolby Vision kept.** The request must include `DOVI` and the video must be copied. The server then writes `-tag:v:0 <tag> -strict -2` [S25]. On 12.x the tag is `hvc1` for profile 8 and `dvh1` otherwise (commit "Use hvc1 for Dolby Vision profile 8", 2026-10-05). On 10.11 it is `dvh1`, or `hvc1` for 8.4. On 10.10 it is always `dvh1` [S25].
- **Manifest signalling.** The master playlist adds `SUPPLEMENTAL-CODECS` with `db1p` or `db4h`, and on 12.x a separate `dvh1` variant for profile 5 [S32].
- **Subtitles.** Burning in a subtitle disables video copy. That happens when `SubtitleMethod=Encode`, the default for PGS in Swiftfin's AVPlayer profile [S27][S23].
- **Profile 7.** If the request lists `HDR10` but not `DOVIWithEL`, the server strips Dolby Vision with `dovi_rpu=strip=1` or `hevc_metadata=remove_dovi=1` and copies the result as HDR10 [S33]. Jellyfin does not convert 7 to 8.1. Swiftfin declares `DOVIWithEL` for AVPlayer [S23], and what AVPlayer then does with a copied dual-layer stream is UNCONFIRMED.

This request copies a profile 8.1 MKV with E-AC-3 audio. The parameter names come from the v12.4 source and are the same in 10.10 and 10.11 [S25].

```
GET /Videos/{itemId}/master.m3u8
  ?MediaSourceId={msid}&DeviceId={deviceId}&PlaySessionId={psid}
  &VideoCodec=hevc
  &AudioCodec=eac3,ac3,aac,flac,alac
  &AudioStreamIndex={n}
  &SegmentContainer=mp4
  &AllowVideoStreamCopy=true&AllowAudioStreamCopy=true&EnableAutoStreamCopy=true
  &TranscodingMaxAudioChannels=8
  &hevc-rangetype=SDR,HDR10,HDR10Plus,HLG,DOVI,DOVIWithHDR10,DOVIWithHDR10Plus,DOVIWithHLG,DOVIWithSDR
Authorization: MediaBrowser Token="{token}"   (or &ApiKey={token})
```

The cleaner route is `POST /Items/{id}/PlaybackInfo` with a `DeviceProfile`. Give it an HLS `TranscodingProfile` with `Container=mp4` and a `CodecProfile` condition on `VideoRangeType` for `hevc`. Then play the returned `TranscodingUrl`. The server adds the same `hevc-rangetype` stream option itself (`StreamInfo.ToUrl` appends `StreamOptions`) [S34]. Swiftfin's AVPlayer profile is a working template [S23].

To confirm a copy, read the session in `GET /Sessions`. `TranscodingInfo.IsVideoDirect` should be `true`. This check is UNCONFIRMED here, because no call ran against a live server.

NuvioTVOS skips the server. It remuxes on the device into a local fMP4 HLS, then switches from mpv to AVPlayer once a real frame is ready, for profile 5 or 8 with E-AC-3, AC-3 or AAC audio [S35].

### Rule: native engine or mpv

Choose the native engine (AVPlayer on the Jellyfin fMP4 HLS remux) only when every condition holds:

1. The video is HEVC with a range type of `DOVI` (profile 5), `DOVIWithHDR10`, `DOVIWithHDR10Plus` (8.1) or `DOVIWithHLG` (8.4).
2. `AVPlayer.eligibleForHDRPlayback` is `true`.
3. The chosen audio track is AAC, AC-3, E-AC-3 (with or without Atmos), FLAC or ALAC, so the server copies it. If the chosen track is TrueHD or DTS, first look for an E-AC-3 or AC-3 track in the same language. If none exists, use mpv by default. Offer a setting that prefers Dolby Vision and has the server encode the audio to E-AC-3. Brief owner to decide.
4. The chosen subtitle is off, or is a text format the app can draw from `/Videos/{id}/{msid}/Subtitles/{index}/Stream.vtt`. A PGS or ASS subtitle forces mpv, because server burn-in kills video copy.

Use mpv for everything else. That covers SDR, HDR10, HDR10+ and HLG, profile 7, and any file the native player fails on. If AVPlayer reports a failure or shows no frame within a few seconds, fall back to mpv at the same position, as NuvioTVOS does [S35].

## 5. TrueHD Atmos through Apple spatial audio

Partly confirmed, by third-party claims only. Apple TV still cannot pass TrueHD through [S4]. Several tvOS players now claim Atmos height channels from TrueHD by decoding it in the app and handing tvOS a spatial PCM bed. tvOS then sends that bed to the receiver as Dolby MAT [S4][S36]:

- AetherEngine has an opt-in `objectAudioRendering` mode behind the `TrueHDObjectAudio` package trait. It needs tvOS 26 or later and 48 kHz TrueHD Atmos [S4].
- "Native Player" is closed source. A forum user reports it sends heights, including DTS:X, inside Dolby MAT 2.0 [S36].
- VidHub converts TrueHD to E-AC-3 JOC at about 1 Mbit/s and passes that through as Atmos [S36].

Firecore staff have not said Infuse supports or plans this [S36]. No Apple API documents it, and none of it was tested on a device. mpv cannot do it, because it outputs channel-based PCM only. The brief keeps this parked, and the facts support that.

## Sources

- [S1] MPVKit README: https://github.com/mpvkit/MPVKit/blob/main/README.md (read 2026-12-07)
- [S2] MPVKit README commits d919424 and 3a27708, 2026-10-09: https://github.com/mpvkit/MPVKit/commits/main/README.md
- [S3] AetherEngine README and releases: https://github.com/superuser404notfound/AetherEngine (tag 7.79.1, 2026-12-07)
- [S4] AetherEngine formats: https://github.com/superuser404notfound/AetherEngine/blob/main/docs/formats.md
- [S5] AetherEngine comparison: https://github.com/superuser404notfound/AetherEngine/blob/main/docs/comparison.md
- [S6] MPVKit releases: https://github.com/mpvkit/MPVKit/releases
- [S7] mpv v0.42.0 release, 2026-11-05: https://github.com/mpv-player/mpv/releases/tag/v0.42.0
- [S8] MPVKit issue #89: https://github.com/mpvkit/MPVKit/issues/89
- [S9] MPVKit Package.swift: https://github.com/mpvkit/MPVKit/blob/main/Package.swift
- [S10] MPVKit tvOS demo: https://github.com/mpvkit/MPVKit/tree/main/Demo/Demo-tvOS/Demo-tvOS/Player/Metal
- [S11] MPVKit PR #73, merged 2026-06-17: https://github.com/mpvkit/MPVKit/pull/73
- [S12] mpv v0.41.0 ao.rst: https://github.com/mpv-player/mpv/blob/v0.41.0/DOCS/man/ao.rst
- [S13] NuvioTVOS MPVPlaybackController.swift: https://github.com/bobsupra/NuvioTVOS/blob/main/tvosApp/NuvioTV/Sources/Core/Player/MPVPlaybackController.swift (read 2026-12-07)
- [S14] MPVKit issue #42: https://github.com/mpvkit/MPVKit/issues/42
- [S15] MPVKit issue #4: https://github.com/mpvkit/MPVKit/issues/4
- [S16] mpv v0.41.0 options.rst: https://github.com/mpv-player/mpv/blob/v0.41.0/DOCS/man/options.rst
- [S17] MPVKit issue #29: https://github.com/mpvkit/MPVKit/issues/29
- [S18] karelrooted/MPVKit README: https://github.com/karelrooted/MPVKit
- [S19] MPVKit issue #67: https://github.com/mpvkit/MPVKit/issues/67
- [S20] mpv v0.41.0 input.rst, properties: https://github.com/mpv-player/mpv/blob/v0.41.0/DOCS/man/input.rst
- [S21] Apple docs: https://developer.apple.com/documentation/avkit/avdisplaymanager , https://developer.apple.com/documentation/avfoundation/avdisplaycriteria/init(refreshrate:formatdescription:) , https://developer.apple.com/documentation/avfoundation/avplayer/availablehdrmodes
- [S22] Apple HLS Authoring Specification, revision 2025-06-26: https://developer.apple.com/documentation/http-live-streaming/hls-authoring-specification-for-apple-devices
- [S23] Swiftfin AVPlayer profile, commit 27b5c53 of 2026-11-11: https://github.com/jellyfin/Swiftfin/blob/main/Shared/Objects/MediaPlayerType/MediaPlayerType+AVPlayer.swift
- [S24] Jellyfin releases: https://github.com/jellyfin/jellyfin/releases
- [S25] DynamicHlsController.cs: https://github.com/jellyfin/jellyfin/blob/v12.4/Jellyfin.Api/Controllers/DynamicHlsController.cs (also read at v10.10.7 and v10.11.11)
- [S26] BaseEncodingJobOptions.cs: https://github.com/jellyfin/jellyfin/blob/v12.4/MediaBrowser.Controller/MediaEncoding/BaseEncodingJobOptions.cs
- [S27] EncodingHelper.cs, `CanStreamCopyVideo` and `CanStreamCopyAudio`: https://github.com/jellyfin/jellyfin/blob/v12.4/MediaBrowser.Controller/MediaEncoding/EncodingHelper.cs
- [S28] StreamingHelpers.cs: https://github.com/jellyfin/jellyfin/blob/v12.4/Jellyfin.Api/Helpers/StreamingHelpers.cs
- [S29] EncodingJobInfo.cs, `GetRequestedRangeTypes`: https://github.com/jellyfin/jellyfin/blob/v12.4/MediaBrowser.Controller/MediaEncoding/EncodingJobInfo.cs
- [S30] VideoRangeType.cs: https://github.com/jellyfin/jellyfin/blob/v12.4/Jellyfin.Data/Enums/VideoRangeType.cs
- [S31] MediaStream.cs: https://github.com/jellyfin/jellyfin/blob/v12.4/MediaBrowser.Model/Entities/MediaStream.cs
- [S32] DynamicHlsHelper.cs: https://github.com/jellyfin/jellyfin/blob/v12.4/Jellyfin.Api/Helpers/DynamicHlsHelper.cs
- [S33] EncodingHelper.cs, `ShouldRemoveDynamicHdrMetadata`: same file as [S27]
- [S34] StreamInfo.cs: https://github.com/jellyfin/jellyfin/blob/v12.4/MediaBrowser.Model/Dlna/StreamInfo.cs
- [S35] NuvioTVOS tvos-beta-3.1 release notes: https://newreleases.io/project/github/bobsupra/NuvioTVOS/release/tvos-beta-3.1
- [S36] Firecore forum thread, posts of 2026-10-31 to 2026-11-02: https://community.firecore.com/t/play-atmos-truehd-dts-x-audio-through-apple-positional-audio-codec-apac/60957?page=3
