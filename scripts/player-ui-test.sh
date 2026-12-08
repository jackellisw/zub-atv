#!/usr/bin/env bash
# Runs PlayerUITests on its own tvOS simulator against the local test server (through
# scripts/ui-test.sh) and files the evidence in docs/screenshots/player-ui/:
#   <name>.png    each screenshot the tests take, scaled to 1920x1080; the transport bar's
#                 buttons and track menus go to docs/screenshots/player-menu/ instead
#   player.log    the app's player log: track picks, reports, segment cards, next episode
#   session.txt   the server's resume point before and after a session
# The app is reinstalled first, so no track choice is remembered from an earlier run.
set -euo pipefail
cd "$(dirname "$0")/.."
sim=${ZEN_UI_SIM:-Zen ATV Player}
out=docs/screenshots/player-ui
menus=docs/screenshots/player-menu
log=build/player-ui.log

xcrun simctl boot "$sim" 2>/dev/null || true
xcrun simctl bootstatus "$sim" -b >/dev/null
app=build/DerivedData/Build/Products/Debug-appletvsimulator/ZenMedia.app
if [[ -d $app ]]; then
  xcrun simctl uninstall "$sim" "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")" || true
fi

mkdir -p build
xcrun simctl spawn "$sim" log stream --level info --style compact \
  --predicate 'subsystem == "ZenPlayer" AND (category == "player" OR category == "debug")' >"$log" 2>&1 & logger=$!
trap 'kill $logger 2>/dev/null || true' EXIT

status=0
ZEN_UI_SIM="$sim" scripts/ui-test.sh -only-testing:ZenMediaUITests/PlayerUITests || status=$?

mkdir -p "$out" "$menus"
for png in build/ui-tests/screenshots/*.png; do
  [[ -e $png ]] || continue
  name=$(basename "$png")
  case $name in
    bar-buttons.png | stats.png | subtitles-menu*.png | audio-menu*.png) dest=$menus ;;
    *) dest=$out ;;
  esac
  sips -Z 1920 "$png" --out "$dest/$name" >/dev/null
done
grep -E "tracks for|chose|next up|playing next|skip |reported|debug play item|session ended" "$log" |
  grep -v "stats state" | sed -E 's/^[0-9-]+ ([0-9:.]+) [A-Za-z]+ +ZenMedia\[[0-9a-f:]+\] /\1 /' >"$out/player.log" || true
grep -h "^resume-position:" build/ui-tests/xcodebuild.log >"$out/session.txt" || true
ls "$out"
exit $status
