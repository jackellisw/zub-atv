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

## Checks

- `scripts/check.sh` runs the package tests on the Mac and builds the app for
  the tvOS simulator.
- `scripts/test-server/` runs a local Jellyfin with test media for end-to-end
  checks. See its README.
- `scripts/player-smoke.sh` plays one test file in the tvOS simulator through
  the app's `-ZenPlayURL` debug entry and saves the player log and screenshots.
  The launch arguments are listed in `App/Sources/DebugPlayer.swift`.
