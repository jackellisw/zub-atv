# Build status

Last updated 2026-12-08. The decision trail is [decisions.tsv](decisions.tsv),
one row per choice with its evidence.

## Where each build step stands

| Step | State | Pull requests |
|---|---|---|
| 1. Jellyfin sign-in, Home, library, details, mpv player | Built, tested in the simulator, against a local Jellyfin and read-only against the owner's | #1–#7, #10, #12–#14, #19, #20 |
| 2. Native Dolby Vision path | Built; DV signalling proven, DV on screen needs the Apple TV | #15 |
| 3. Theming and presets | Built | #16 |
| 4. Discover page with Seerr | Built | #8, #18 |
| 5. Stremio addons | Built | #9, #18 |
| 6. Emby, then Plex | Emby built (#11, #17). Plex parked by the owner | #11, #17 |

## Decisions made during the build

These filled gaps the brief left open or changed a plan after measuring.

- **Bundle id:** `io.github.jackellisw.zenmedia` as a placeholder in
  `Config/Base.xcconfig`. Override it, with your team id, in
  `Config/Local.xcconfig` (see the README).
- **No TMDB key.** Discover and "Not in your library" search read TMDB data
  through Seerr's own endpoints.
- **Seerr sign-in without typing.** The app approves Seerr's Quick Connect code
  through its own Jellyfin session. Password is the fallback (and the only
  path on Emby).
- **Sync** is a full pull once, then a fingerprint sweep (id, etag, watched
  state) on launch and on return to the foreground. Jellyfin's date filters
  miss watched-state changes and deletions. On the owner's server the sweep
  takes 2.0 s and the first pull 4.3 s (measured, PR #12).
- **Native engine rule:** AVPlayer only for HEVC Dolby Vision 5/8 with an
  AVPlayer-decodable audio track and no PGS/ASS subtitle in use; everything
  else plays through mpv, which is also the fallback. 88.6% of the owner's
  2,672 Dolby Vision titles qualify.
- **Deviation from "always plays the original file":** the native Dolby Vision
  path plays a Jellyfin HLS remux (a server ffmpeg job per play, video and
  audio copied, never re-encoded). The app strips the H.264 transcode variant
  Jellyfin adds to the playlist, so a transcode can only happen if that trim
  fails. mpv always plays the original file.
- **Library grid** is a UIKit collection view: SwiftUI's grid dropped frames
  even with plain cells (measured, PR #14).
- **Preset contents** (the brief left this open): Home row order and
  visibility, grid style per library, poster size, titles under posters,
  details layout, accent colour, background. Built-ins: Zen, Cinema, Compact.
- **Hero banner** (asked for after the brief): Home opens on up to eight
  trending movies and shows from Seerr. A title the server has opens its
  details page and shows the server's backdrop and logo; the rest open the
  Discover title page. Signed out of Seerr, the library's newest titles stand
  in. The last list is kept in `hero.json` in the cache folder, so it shows
  at launch, and is refreshed after each sync. It is the Home row "Featured",
  so presets can hide or move it; presets saved before it get it first.
- **Secrets** (server token, Seerr session, addon links with debrid keys) live
  in the Keychain. Settings, presets and addon progress live in UserDefaults.
  The library and artwork live in Caches and rebuild from the server.
- **AetherEngine** (an AVPlayer-based engine its author says does DV, Atmos and
  every container) was noted, not adopted; the owner chose mpv, and the facts
  that would justify a switch need the Apple TV.

## Tested against the owner's server

Read-only, in the simulator (indicative only; PR #19,
`scripts/owner-smoke.sh`):

- First sync after sign-in: 7.0 s. The cache holds 688 movies, 301 series
  and 10,907 episodes, the same as the server reports. Collections, books and
  music stay out of the grids.
- Launch to Home with content from a warm cache: median 381 ms (budget 1.5 s).
- The smoke test found posters loading seconds late on a first browse; fixed
  in PR #20 (visible posters now land before the scroll comes to rest on a
  slow test server; details artwork 1.8 s to 0.34 s).
- The test signed in from a few throwaway simulators and never signed out,
  so the server lists some extra "Zen Media" and "Zen Dev Mac" devices. Remove
  them under Dashboard › Devices.

## Check on the Apple TV

The simulator cannot show HDR, Dolby Vision, real decoding or real speed.

1. Install with `scripts/install-tv.sh` (README). Sign in with Quick Connect.
2. Speed budgets: cold launch to Home from cache under 1.5 s; grids steady
   while scrolling hard; first frame under 1 s; seek under 0.5 s.
3. A Dolby Vision 8.1 title: the TV should switch to Dolby Vision. Swipe down
   → Stats should read engine native and Dolby Vision. A profile 7 title
   should play through mpv as HDR10.
4. A 4K HDR10 remux with TrueHD: plays through mpv, no dropped frames in Stats,
   multichannel PCM to the TV or soundbar.
5. Frame-rate matching: a 23.976 fps film should switch the TV to 24 Hz when
   Match Content is on in tvOS settings.
6. Discovery: whether the server list finds the server on its own. tvOS may
   require a multicast entitlement a free account cannot get; typing the
   address always works.
7. Skip Intro needs a segment provider plugin (for example Intro Skipper) on
   the server; without one the button never appears.
8. Addons: install a real debrid addon by pasting its link from the iPhone
   keyboard, and check a stream plays and seeks.

## Known gaps

- Plex is parked.
- The hero banner adds about 10 ms to warm launch in the simulator (Home's
  first frame, median of 18 interleaved launches, 157 to 167 ms from app
  code). About 6 ms is its More Info button, the cost of any focusable
  control in the banner on that frame; about 1.3 ms is reading `hero.json`.
  Check it on the Apple TV.
- Emby has no Quick Connect and no scrubbing thumbnails (its BIF format does
  not fit the tile-sheet model).
- Not verified in the UI: the season chooser for show requests, Seerr on an
  Emby account, addon reordering, iPhone keyboard entry, real debrid addons.
- H.264 hardware decoding fails in the simulator only (falls back to software);
  confirm on the device.
- The display-mode switch (frame rate and HDR) has never run; the simulator
  reports Match Content as off.
- Native playback chosen by the rule has only run in the simulator with a
  forced flag, because the simulator refuses HEVC behind a master playlist.
- Choosing a non-default audio track makes mpv set up audio twice, adding
  about 0.2 s to the first frame (PR #10 follow-up).
- Addon streams always play through mpv, so addon titles never get true Dolby
  Vision.
- The remux's segments can run longer than the playlist states (11.9 s
  against 6 s on one title), which may slow seeks on the native path.
- There is no CI. Every merge rests on a local run of `scripts/check.sh` and,
  for screen changes, `scripts/ui-test.sh`. Live tests skip when the local
  test servers are down.

## How the work is checked

- `scripts/check.sh`: all package tests on the Mac (including live tests when
  the local test servers run) and a tvOS simulator build.
- `scripts/ui-test.sh`: UI tests driving the app with the Siri Remote against
  the local servers. `scripts/perf-ui.sh`: launch and grid-scroll timings.
- `scripts/test-server/`: local Jellyfin, Emby, Seerr, a fake addon and test
  media, all set up through their APIs.
