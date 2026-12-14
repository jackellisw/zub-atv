<div align="center">

<img src="docs/screenshots/readme/icon.svg" width="200" alt="Zen Media icon">

# Zen Media

**A fast, native Apple TV app for your Jellyfin library.**<br>
It plays movies and TV shows from any file, finds and requests new titles through Seerr,
and changes its look with presets.

![tvOS 27](https://img.shields.io/badge/tvOS-27-black?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20UIKit-0A84FF)
![Jellyfin](https://img.shields.io/badge/Jellyfin-supported-AA5CC3?logo=jellyfin&logoColor=white)
![Emby](https://img.shields.io/badge/Emby-supported-52B54B?logo=emby&logoColor=white)
![mpv](https://img.shields.io/badge/player-mpv%20%2B%20AVPlayer-691F69)

<br>

<img src="docs/screenshots/readme/home.jpg" alt="Zen Media's Home screen with The Odyssey in the hero banner">

<sub>The screenshots come from an Apple TV 4K signed in to a Jellyfin server.</sub>

</div>

---

## Home

Home opens on a banner of trending titles. Continue Watching, Next Up, Recently Added
and a row for each library follow it. A preset can reorder or hide any row.

<img src="docs/screenshots/readme/home-rows.jpg" alt="Home with Continue Watching and Next Up rows">

Browsing reads from a local cache, so it never waits on the network.

## Libraries

Each library opens on its own page with Recently Added and Continue Watching rows. With
Seerr signed in, the page also shows Trending, Popular and "Popular on" rows for Netflix,
Apple TV+, HBO Max, Disney+, Prime Video and Paramount+. All Movies opens the full grid.
The grid is a UIKit collection view with an A to Z rail on its right edge.

<table>
  <tr>
    <td><img src="docs/screenshots/readme/library.jpg" alt="The Movies library page"></td>
    <td><img src="docs/screenshots/readme/grid.jpg" alt="The Movies grid with its A to Z rail"></td>
  </tr>
  <tr>
    <td align="center"><sub>Library page</sub></td>
    <td align="center"><sub>Full grid, sorted by name</sub></td>
  </tr>
</table>

## Details

The details page shows the title's logo, ratings, and 4K and Dolby Vision badges. Play,
Mark Watched and Trailer sit in one row of small buttons under the summary. Below them are
cast and crew, More Like This, and, for a show, its seasons and episodes. The title's
theme song plays once when the page opens.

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

## Discover

Discover lists trending and popular titles from TMDB. The app reads them through Seerr,
so it needs no TMDB key of its own. Badges mark titles already in your library and titles
Seerr is still processing. A title your server lacks can play through a Stremio addon, or
you can request it through Seerr.

<img src="docs/screenshots/readme/discover.jpg" alt="Discover with Trending and Popular Movies rows">

## Settings

Settings changes the look, picks which libraries appear in the top bar, sets the theme
music volume, chooses what the details page shows, and manages Seerr and addons.

<img src="docs/screenshots/readme/settings.jpg" alt="Settings with Look focused">

## Features

### Sources

- Zen Media works with Jellyfin and Emby servers.
- You sign in with a Quick Connect code, or with a username and password.
- The app syncs the whole library once. After that it checks for changes at launch and
  whenever it returns to the foreground. It keeps artwork on disk.
- Stremio addons play titles the server lacks. The app speaks the Stremio addon protocol
  unchanged, so an existing addon installs from its manifest link.
- A Seerr request takes one press for a movie. For a show you pick the seasons. Badges
  show each request's status.

### Player

- mpv plays MKV, 4K HDR remuxes and HDR10, with ASS, SSA and PGS subtitles. It plays the
  original file and never asks the server to transcode.
- AVPlayer plays Dolby Vision profiles 5 and 8, so the TV switches to Dolby Vision.
- The player shows scrubbing thumbnails and Skip Intro and Skip Credits buttons, starts
  the next episode, and matches the TV's frame rate and HDR mode to the video.
- It remembers your audio and subtitle choices for each show. A title with no saved
  choice starts with your most recent one.
- A stats overlay shows the engine, the video format and network usage.

### Looks

- The app ships with the presets Zen, Cinema and Compact, plus four more.
- A preset sets the Home rows, the grid style, card shape and size, captions, the focus
  effect, corners, the palette, the accent colour and the hero banner.
- You can copy any preset and edit it with a live preview.

## Speed

The app has these speed budgets. They are measured on an Apple TV, because the
simulator cannot show real decoding or speed.

| Measure | Budget |
|---|---|
| Cold launch to Home, from cache | 1.5 s |
| Grid scrolling | a steady 60 fps |
| Press Play to first frame | 1 s |
| Seek | 0.5 s |
| 4K remux playback | no dropped frames |

With a library of 688 movies and 301 series, a warm launch reached Home with content in
a median of 381 ms in the simulator.

## Build and run

1. Install XcodeGen once: `brew install xcodegen`.
2. Generate the Xcode project: `xcodegen generate`. XcodeGen builds the project from
   `project.yml`. The project is not committed, so rerun this after pulling.
3. To install on your Apple TV, create `Config/Local.xcconfig` with your team id and a
   bundle id unique to your Apple account:
   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ZEN_BUNDLE_ID = com.yourname.zenmedia
   ```
4. Open `ZenMedia.xcodeproj`, pick your Apple TV, and run.

You can also use `scripts/install-tv.sh`. It needs Xcode signed in to your Apple account
and the Apple TV paired in Xcode's Devices and Simulators window. The script finds the TV
and your team, builds Release, installs the app and launches it. On a free account the
app stops opening after 7 days, so rerun the script to reinstall it.

Build progress is in [docs/STATUS.md](docs/STATUS.md). Every decision and its evidence is
in [docs/decisions.tsv](docs/decisions.tsv).

## Checks

Every pull request runs [`.github/workflows/checks.yml`](.github/workflows/checks.yml) on
Xcode 27.2. It runs SwiftLint, ShellCheck and actionlint, then the ZenKit package tests,
then a tvOS simulator build of the app and its UI tests. SwiftLint fails only on
violations a change adds. The violations already in the code are listed in
`.swiftlint-baseline.json`. The UI tests need the local test servers, so they run only on
your Mac.

These scripts run checks locally:

- `scripts/check.sh` runs the package tests on the Mac and builds the app for the tvOS
  simulator.
- `scripts/test-server/` runs a local Jellyfin with test media for end-to-end checks.
  Its README explains the setup.
- `scripts/player-smoke.sh` plays one test file in the tvOS simulator through the app's
  `-ZenPlayURL` debug entry. It saves the player log and screenshots. The launch
  arguments are listed in `App/Sources/Player/DebugPlayer.swift`.
- `scripts/ui-test.sh` drives the app with the Siri Remote against the test server. It
  runs one test class per simulator on 4 simulators that stay booted, each signed in as
  its own `up.sh` user, and exports the screenshots. A run takes about 3 minutes, so
  `check.sh` leaves it out. The script rebuilds only when sources change.
  `scripts/ui-test.sh --changed` runs the classes your changes touch, and
  `scripts/ui-test.sh PlayerUITests` runs one class.
- `scripts/discover-ui-test.sh` runs the Discover, Search, Seerr and addon UI tests
  against the test Jellyfin, Seerr and a fake Stremio addon. It files their screenshots
  in `docs/screenshots/discover/`.
- `scripts/hero-ui-test.sh` runs the hero banner's UI tests and files their screenshots
  in `docs/screenshots/hero/`. The tests cover trending titles from Seerr, the fallback
  to library titles, and hiding the banner in Look.
- `scripts/perf-ui.sh` measures grid scrolling and warm launch on the simulator against
  a second Jellyfin with 425 movies, which `scripts/test-server/bulk-up.sh` starts. The
  simulator numbers are indicative only. Measure on the Apple TV before trusting them.

---

<div align="center">
<sub>Zen Media is a personal project, installed from Xcode. The movie and show artwork in
the screenshots belongs to its owners and comes from the Jellyfin server and TMDB.</sub>
</div>
