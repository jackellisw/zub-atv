<div align="center">

<img src="docs/screenshots/readme/icon.svg" width="200" alt="Zen Media icon">

# Zen Media

**A fast, native Apple TV app for your Jellyfin library.**<br>
Movies and TV shows, a player that handles any file, Discover with Seerr requests,
and looks you can change with presets.

![tvOS 27](https://img.shields.io/badge/tvOS-27-black?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20UIKit-0A84FF)
![Jellyfin](https://img.shields.io/badge/Jellyfin-supported-AA5CC3?logo=jellyfin&logoColor=white)
![Emby](https://img.shields.io/badge/Emby-supported-52B54B?logo=emby&logoColor=white)
![mpv](https://img.shields.io/badge/player-mpv%20%2B%20AVPlayer-691F69)

<br>

<img src="docs/screenshots/readme/home.jpg" alt="Zen Media's Home screen with The Odyssey in the hero banner">

<sub>Every screenshot here was taken on an Apple TV 4K, signed in to a real Jellyfin server.</sub>

</div>

---

## Why

Zen Media replaces Kodi and VidHub on one Apple TV. It keeps the parts that worked and
drops the parts that didn't:

| | Keep | Fix |
|---|---|---|
| **Kodi** | Plays any file. Plenty of theming. | Slow, even on fast hardware. |
| **VidHub** | Polished, shows network usage while streaming. | Oversized Play buttons, no theming or presets, no Discover, no Seerr, no addons. |

The goal is to beat both on speed. Browsing reads from a local cache, so it never
waits on the network.

## A look around

### Home

A hero banner of trending titles comes first, then Continue Watching, Next Up,
Recently Added and a row for each library. Presets can reorder or hide any row.

<img src="docs/screenshots/readme/home-rows.jpg" alt="Home with Continue Watching and Next Up rows">

### Libraries

Each library opens on a page of its own: Recently Added, Continue Watching, and, with
Seerr signed in, Trending, Popular and "Popular on" rows for the big streaming
services. **All Movies** opens the full grid, which scrolls on a UIKit collection view
and has an A–Z rail.

<table>
  <tr>
    <td><img src="docs/screenshots/readme/library.jpg" alt="The Movies library page"></td>
    <td><img src="docs/screenshots/readme/grid.jpg" alt="The Movies grid with its A–Z rail"></td>
  </tr>
  <tr>
    <td align="center"><sub>Library page</sub></td>
    <td align="center"><sub>Full grid, sorted by name, with the A–Z rail</sub></td>
  </tr>
</table>

### Details

Laid out like the Apple TV app, with small buttons that stay out of the artwork's way.
It shows the title's logo, ratings, 4K and Dolby Vision badges, cast and crew, and
More Like This. The title's theme song plays once, the way Plex does it.

<table>
  <tr>
    <td><img src="docs/screenshots/readme/movie-details.jpg" alt="Black Widow's details page"></td>
    <td><img src="docs/screenshots/readme/movie-extras.jpg" alt="Cast and crew and More Like This"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/readme/show-details.jpg" alt="Slow Horses' details page"></td>
    <td><img src="docs/screenshots/readme/show-episodes.jpg" alt="Slow Horses' seasons and episodes"></td>
  </tr>
</table>

### Discover

Trending and popular titles from TMDB, read through Seerr, so the app needs no TMDB
key of its own. Badges show what's already in your library and what Seerr is still
processing. Titles your server doesn't have can play through a Stremio addon or be
requested through Seerr.

<img src="docs/screenshots/readme/discover.jpg" alt="Discover with Trending and Popular Movies rows">

### Settings

Change the look, choose which libraries sit in the top bar, set theme music, pick
what the details page shows, and manage Seerr and addons.

<img src="docs/screenshots/readme/settings.jpg" alt="Settings with Look focused">

## Features

**Sources**
- Jellyfin first; Emby too. Plex is parked.
- Sign in with Quick Connect, or with a username and password.
- One full sync, then a quick sweep on launch and whenever the app comes back to the
  foreground. Artwork is cached on disk.
- **Stremio addons** cover titles the server lacks. They speak the protocol
  unchanged, so existing addons install from their manifest link.
- **Seerr** requests: one press for a movie, a season picker for shows, and status
  badges throughout.

**Player**
- **mpv** plays everything: MKV, 4K HDR remuxes, HDR10, and ASS/SSA and PGS
  subtitles. It always plays the original file, never a transcode.
- **AVPlayer** takes Dolby Vision profiles 5 and 8, so the TV shows true Dolby
  Vision.
- The controls are drawn by the app and modelled on Apple's player: scrubbing
  thumbnails, skip intro and credits, automatic next episode, and frame-rate and HDR
  matching.
- It remembers your audio and subtitle choices.
- A stats overlay shows the engine, the format and network usage.

**Looks**
- Built-in presets (Zen, Cinema, Compact) and looks modelled on the big streaming
  apps. None of them uses those apps' logos, fonts or artwork.
- Presets set Home rows, grid style, card shape and size, captions, focus effect,
  corners, palette, accent colour and the hero style.
- Copy any preset and edit it, with a live preview.

## Speed

The budgets the app is held to. They are measured on the real Apple TV, since the
simulator cannot show real decoding or speed.

| Measure | Budget |
|---|---|
| Cold launch to Home, from cache | 1.5 s |
| Grid scrolling | a steady 60 fps |
| Press Play to first frame | 1 s |
| Seek | 0.5 s |
| 4K remux playback | no dropped frames |

Against a 688-movie, 301-series library, a warm launch reached Home with content in a
median of 381 ms in the simulator.

## Build and run

1. Install XcodeGen once: `brew install xcodegen`.
2. Generate the Xcode project: `xcodegen generate`. The project is generated from
   `project.yml` and is not committed, so rerun this after pulling.
3. To install on your Apple TV, create `Config/Local.xcconfig` with your team id and a
   bundle id unique to your Apple account:
   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ZEN_BUNDLE_ID = com.yourname.zenmedia
   ```
4. Open `ZenMedia.xcodeproj`, pick your Apple TV, and run.

Or, once Xcode is signed in to your Apple account and the Apple TV is paired
(Xcode › Window › Devices and Simulators), run `scripts/install-tv.sh`. It finds the
TV and your team, then builds Release, installs it and launches it. On a free account
the app stops opening after 7 days; rerun the script to reinstall it.

## Project layout

```
App/                 the tvOS app: Browse, Discover, Search, Player, Settings, Setup, Addons
Packages/ZenKit/     Swift packages, testable on the Mac
  ZenCore            shared models
  ZenCache           SQLite library cache, artwork and theme songs (GRDB)
  MediaBrowserKit    the API Jellyfin and Emby share
  JellyfinKit        Jellyfin client
  EmbyKit            Emby client
  SeerrKit           Seerr client: requests, and TMDB data through Seerr
  AddonKit           Stremio addon client
  ZenDiscover        Discover, the hero and library pages: where TMDB titles meet the library
  ZenPlayer          mpv (MPVKit) and AVPlayer behind one player, plus display matching
  ZenLook            presets and the top bar's libraries
UITests/             UI tests that drive the app with the Siri Remote
scripts/             build, install, test and measurement scripts
docs/                status, decisions, research and screenshots
```

Build progress is in [docs/STATUS.md](docs/STATUS.md), and every decision and its
evidence is in [docs/decisions.tsv](docs/decisions.tsv).

## Checks

Every pull request runs [`.github/workflows/checks.yml`](.github/workflows/checks.yml):
SwiftLint, ShellCheck and actionlint, the ZenKit package tests, and a tvOS simulator build
of the app and its UI tests, on Xcode 27.2. SwiftLint fails only on violations a change
adds; the ones already there are listed in `.swiftlint-baseline.json`. The UI tests need
the local test servers, so they run locally only.

Locally:

- `scripts/check.sh` runs the package tests on the Mac and builds the app for the tvOS
  simulator.
- `scripts/test-server/` runs a local Jellyfin with test media for end-to-end checks.
  See its README.
- `scripts/player-smoke.sh` plays one test file in the tvOS simulator through the
  app's `-ZenPlayURL` debug entry and saves the player log and screenshots. The
  launch arguments are listed in `App/Sources/Player/DebugPlayer.swift`.
- `scripts/ui-test.sh` drives the app with the Siri Remote against the test server.
  It runs one test class per simulator on 4 simulators kept booted, each signed in as
  its own `up.sh` user, and exports the screenshots. It takes about 3 minutes, so
  `check.sh` leaves it out. It rebuilds only when sources change.
  `scripts/ui-test.sh --changed` runs the classes your changes touch, and
  `scripts/ui-test.sh PlayerUITests` runs one class.
- `scripts/discover-ui-test.sh` runs the Discover, Search, Seerr and addon UI tests
  against the test Jellyfin, Seerr and a fake Stremio addon, and files their
  screenshots in `docs/screenshots/discover/`.
- `scripts/hero-ui-test.sh` runs the hero banner's UI tests (trending titles through
  Seerr, the library fallback, hiding it in Look) and files their screenshots in
  `docs/screenshots/hero/`.
- `scripts/perf-ui.sh` measures grid scrolling and warm launch on the simulator
  against a second Jellyfin with 425 movies (`scripts/test-server/bulk-up.sh`). The
  numbers are indicative; the real Apple TV has the final say.

---

<div align="center">
<sub>Personal project, installed from Xcode. Movie and show artwork in the screenshots
belongs to its owners and comes from the signed-in Jellyfin server and TMDB.</sub>
</div>
