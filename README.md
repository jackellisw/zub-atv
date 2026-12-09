<img src="assets/icon.svg" width="64" height="64" alt="">

# Zen Media

A native Apple TV app for movies and TV shows from a Jellyfin server. The
product brief is [PROJECT_BRIEF.md](PROJECT_BRIEF.md); build progress is in
[docs/STATUS.md](docs/STATUS.md).

## Build and run

1. Install XcodeGen once: `brew install xcodegen`.
2. Generate the Xcode project: `xcodegen generate`. The project is generated
   from `project.yml` and is not committed, so rerun this after pulling.
3. To install on your Apple TV, create `Config/Local.xcconfig` with your team
   id and a bundle id unique to your Apple account:
   ```
   DEVELOPMENT_TEAM = ABCDE12345
   ZEN_BUNDLE_ID = com.yourname.zenmedia
   ```
4. Open `ZenMedia.xcodeproj`, pick your Apple TV, and run.

Or, once Xcode is signed in to your Apple account and the Apple TV is paired
(Xcode > Window > Devices and Simulators), run `scripts/install-tv.sh`. It
finds the TV and your team, builds Release, installs and launches. With a free
account the install stops opening after 7 days; rerun the script.

## Checks

- `scripts/check.sh` runs the package tests on the Mac and builds the app for
  the tvOS simulator.
- `scripts/test-server/` runs a local Jellyfin with test media for end-to-end
  checks. See its README.
- `scripts/player-smoke.sh` plays one test file in the tvOS simulator through
  the app's `-ZenPlayURL` debug entry and saves the player log and screenshots.
  The launch arguments are listed in `App/Sources/Player/DebugPlayer.swift`.
- `scripts/ui-test.sh` drives the app with the Siri Remote against the test server, one class per simulator on 4 kept-booted simulators, each signed in as its own up.sh user, and exports the screenshots; about 2.5 minutes, so `check.sh` leaves it out.
  It rebuilds only when sources change; `scripts/ui-test.sh --changed` runs the classes your changes touch, and `scripts/ui-test.sh PlayerUITests` one class.
- `scripts/discover-ui-test.sh` runs the Discover, Search, Seerr and addon UI tests
  against the test Jellyfin, Seerr and a fake Stremio addon, and files their
  screenshots in `docs/screenshots/discover/`.
- `scripts/hero-ui-test.sh` runs the hero banner's UI tests (trending titles
  through Seerr, the library fallback, hiding it in Look) and files their
  screenshots in `docs/screenshots/hero/`.
- `scripts/perf-ui.sh` measures grid scrolling and warm launch on the
  simulator against a second Jellyfin with 425 movies
  (`scripts/test-server/bulk-up.sh`). The numbers are indicative; the real
  Apple TV is the judge.
