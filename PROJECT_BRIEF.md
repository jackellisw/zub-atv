# Zen Media: project brief

Agreed with the owner on 2026-12-07 through a design interview. This file is the
starting point for whoever builds the app. Every decision below was put to the
owner and accepted, unless it is listed under "Not yet decided" or "Facts to
re-check".

**Status:** the owner asked for the build on 2026-12-07. Progress and decisions
made during the build are in `docs/STATUS.md`.

## What it is

Zen Media is a native Apple TV app for movies and TV shows. It replaces Kodi and
VidHub for one person, the owner.

- Personal use only, installed from Xcode. An App Store release is a distant
  maybe, so avoid choices that would block one, but do not design for it.
- Apple TV only. iPhone, iPad and Mac versions are parked.
- The repo and folder are named `zub-atv`; the app's name is **Zen Media**.

### Why it exists

| App | Keep | Fix |
|---|---|---|
| Kodi | The player plays any file. Good theming options. | Runs badly even on powerful devices. |
| VidHub | Excellent overall. Shows network usage while streaming. | Clunky details page with oversized Play and Resume buttons. No layout changes, no theming, no presets. No discover page or Seerr integration. No Stremio-style addons. |

The goal is to beat both on performance and speed.

## The owner's setup

- **Apple TV:** an Apple TV 4K, "the one before the 2026 release" in the
  owner's words. The exact generation was not confirmed.
- **Sound:** mostly the TV's speakers, sometimes a soundbar. No receiver.
- **Server:** Jellyfin, on the same home network as the Apple TV.
- **Library:** 425 movies, 299 shows, about 10,900 episodes.
- **Seerr:** already running.
- **Debrid:** TorBox, used on the Apple TV side only. The server itself is fed
  by Usenet.
- **Apple account:** free, not the paid developer programme.
- **Mac:** Xcode 27.2 is installed. No Apple TV simulator showed up in the
  device list, so one has to be added for layout work.

## Content sources

1. **Jellyfin first.** The server is the source of truth for the library,
   artwork, metadata and watched state.
2. The app keeps a local cache so browsing never waits on the network.
3. The app always plays the original file. It never asks the server to
   transcode.
4. **Stremio/Nuvio addons** cover titles the server does not have.
   - Speak the Stremio addon protocol unchanged (addons are web services
     installed by a `manifest.json` link), so existing addons work.
   - Play direct web links only. No built-in torrent engine.
   - No direct TorBox integration. The debrid key travels inside the addon's
     install link.
   - Addons supply streams only. They do not add catalogue rows; TMDB drives
     all browsing.
   - A title that is on the server shows only the server copy. Addon streams
     appear only for titles the server lacks.
   - Pressing Play starts the first stream the addon returns. A "Sources"
     button lists the rest.
   - Watch progress for addon streams is stored on the Apple TV only.
5. **Emby, then Plex,** come last. Emby goes first because Jellyfin began as a
   fork of Emby, so their APIs are close.

Content is movies and TV shows only. No live TV, music, photos or games.

## Player

- **Engine:** mpv first, so every file plays. Then add Apple's native video
  path for true Dolby Vision. Both sit behind one player interface.
  - Reason: reports say mpv-based players on Apple TV show Dolby Vision files
    as HDR10, and true Dolby Vision works only through Apple's own path, for
    profiles 5 and 8.
  - Use the prebuilt MPVKit package instead of compiling mpv and FFmpeg.
- **Format bar:** everything Kodi plays. MKV, 4K HDR remuxes, HDR10 and Dolby
  Vision, ASS/SSA and PGS subtitles.
- **Audio:** TrueHD and DTS-HD are decoded to multichannel PCM. Apple TV does
  not allow them to be passed through, so Atmos and DTS:X height effects are
  lost. Accepted for version 1.
- **Controls:** the app draws its own, modelled on Apple's player (swipe to
  scrub, swipe down for audio and subtitle tracks).
- **Features in the first player:**
  - scrubbing preview thumbnails from Jellyfin
  - skip intro and credits from Jellyfin's segment data
  - automatic next episode
  - frame-rate and HDR matching
  - remembered audio and subtitle choices
  - a stats overlay that includes network usage
- **Subtitles:** from the file and the server only. No online subtitle search.

## Screens

- **Home:** Continue Watching, Next Up, Recently Added and a row per library.
  Rows can be reordered and hidden through presets.
- **Details page:** laid out like the Apple TV app, with compact, well-placed
  buttons. Show only the ratings Jellyfin already provides.
- **Discover:** trending and popular titles from TMDB. A title not on the
  server offers Play through an addon first, when an addon has a stream, and
  Request through Seerr second.
- **Search:** one search box. Server results first, then a "Not in your
  library" section from TMDB.
- **Seerr:** sign in with the Jellyfin account. One press to request a movie,
  season choice for a show, and a status badge (requested, available). No
  quality-profile choices and no request management.
- **Setup:** find the Jellyfin server on the network automatically and sign in
  with Jellyfin's Quick Connect code, with username and password as a
  fallback. Addons are installed by pasting the manifest link from the
  iPhone's keyboard.

## Customisation

- Built-in options only: home screen rows, grid styles (poster, landscape,
  list), details-page variants, colours and backgrounds.
- Combinations are saved as named presets.
- No skin engine and no third-party skins. Kodi's skin scripting is part of
  why it is slow.

## Speed budgets

Measured on the owner's home network, on the real Apple TV.

| Measure | Budget |
|---|---|
| Cold launch to home screen (from cache) | 1.5 seconds |
| Grid scrolling | steady 60 frames per second, no dropped frames |
| Press play to first frame | 1 second |
| Seek | 0.5 seconds |
| 4K remux playback | no dropped frames |

The owner ranked the slowness that matters: library navigation, time to first
frame, seeking, and heavy-file playback. Scan speed and launch time were not
picked as priorities.

## Build order

1. Jellyfin sign-in, home, library, details page and the mpv player
2. Native Dolby Vision path
3. Theming and presets
4. Discover page with Seerr
5. Stremio addons
6. Emby, then Plex

## How it's built

- Native Swift, targeting only the current tvOS. No support for older Apple TV
  models.
- SwiftUI for most screens. Use UIKit collection views for the large grids if
  SwiftUI cannot hold 60 frames per second.
- SQLite for the local cache.
- Separate modules for the player, the Jellyfin client and the addon client,
  so Emby and Plex slot in later.
- One server and one account in version 1. Store data per server and user so
  profile switching can be added without a rewrite.
- Sync the whole library's metadata once, then fetch changes on launch and
  when the app returns to the foreground. Cache artwork on disk.
- Test speed and playback on the real Apple TV. The simulator cannot show HDR
  or real performance; use it for layout only.

### Constraints from the free Apple account

- The app stops opening 7 days after each install and must be reinstalled from
  Xcode. The owner accepts this for now and may move to the paid account
  later.
- iCloud storage appears to need a paid account, so do not rely on it.

### Storage on the Apple TV

Apple's guidance gives a tvOS app only about 500 KB of guaranteed local
storage. Everything else sits in a cache folder that tvOS may clear when space
runs low. Plan for the worst case:

- **Small guaranteed store:** settings, presets, addon links and addon watch
  progress.
- **Rebuildable cache:** the library database and artwork. If tvOS clears
  them, sync again from Jellyfin.

## Parked for later

- Continue Watching on the Apple TV's Top Shelf
- Trakt sync
- Online subtitle search
- Extra rating sources
- Multiple profiles and multiple servers
- Atmos from TrueHD through Apple spatial audio
- iPhone, iPad and Mac versions
- App Store release

## Not yet decided

- The bundle identifier.
- The exact list of options a preset controls. Design this when build step 3
  starts.
- Whether the owner uses Trakt (asked, not answered).

## Facts to re-check before relying on them

These came from web searches on 2026-12-07, mostly community posts, or from
general knowledge. None was tested on a device.

- **Dolby Vision through mpv.** The claim that mpv shows Dolby Vision as HDR10
  on Apple TV, and that the native path handles profiles 5 and 8 only, comes
  from a third-party app's release notes.
- **MPVKit readiness.** One fork's README called its newer renderer not
  production ready. Evaluate the package before committing to it.
- **TrueHD Atmos as spatial audio.** One late-2026 report says a player does
  this on tvOS 26. It was not confirmed.
- **tvOS storage limits.** The 500 KB figure and the cache-clearing behaviour
  come from older Apple guidance and forum posts. Some developers report the
  cache persisting in practice.
- **Free-account limits.** The 7-day expiry is from Apple's membership page.
  That iCloud is unavailable on a free account is likely but was not found
  stated outright.
- **Jellyfin and Seerr features.** Quick Connect, server discovery on the
  local network, intro and credit segments, scrubbing thumbnails, and Seerr
  sign-in with a Jellyfin account were assumed from general knowledge. Confirm
  each against the current API documentation for the owner's server versions.
- **KSPlayer** was considered and rejected as the engine. It is GPL-licensed by
  default with a paid LGPL option.

### Sources

- [NuvioTVOS release notes: MPVKit HDR10 fallback and native Dolby Vision path](https://newreleases.io/project/github/bobsupra/NuvioTVOS/release/tvos-beta-3.1)
- [mpvkit/MPVKit](https://github.com/mpvkit/MPVKit)
- [kingslay/KSPlayer](https://github.com/kingslay/KSPlayer)
- [Plex forum: Apple TV and TrueHD/DTS-HD](https://forums.plex.tv/t/apple-tv-4k-can-pms-send-the-dolby-truhd-or-dts-hd-stream-directly/693002)
- [ecoustics: Apple TV 4K and TrueHD Atmos](https://www.ecoustics.com/news/apple-tv-4k-dolby-truehd-atmos-workaround/)
- [Firecore forum: TrueHD Atmos through Apple spatial audio](https://community.firecore.com/t/play-atmos-truehd-dts-x-audio-through-apple-positional-audio-codec-apac/60957.md?page=3)
- [ElfHosted: Nuvio addons guide](https://docs.elfhosted.com/nuvio/index.md)
- [Apple: Choosing a Membership](https://developer.apple.com/support/compare-memberships)
- [Apple: Supported capabilities (tvOS)](https://developer.apple.com/help/account/reference/supported-capabilities-tvos)
- [Apple developer forum: No local storage, what about settings, state?](https://developer.apple.com/forums/thread/16967)
- [Pulse pull request quoting the 500 KB limit](https://github.com/kean/Pulse/pull/172)
