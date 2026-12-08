#!/usr/bin/env bash
# Runs DiscoverUITests on its own tvOS simulator against the local test servers (through
# scripts/ui-test.sh, which starts the fake addon) and files each screenshot the tests take
# in docs/screenshots/discover/, scaled to 1920x1080. Needs Jellyfin (test-server/up.sh)
# and Seerr (test-server/seerr-up.sh); the tests skip without Seerr.
set -euo pipefail
cd "$(dirname "$0")/.."
out=docs/screenshots/discover

status=0
ZEN_UI_SIM="${ZEN_UI_SIM:-Zen ATV Discover}" scripts/ui-test.sh -only-testing:ZenMediaUITests/DiscoverUITests || status=$?

mkdir -p "$out"
for png in build/ui-tests/screenshots/*.png; do
  [[ -e $png ]] && sips -Z 1920 "$png" --out "$out/$(basename "$png")" >/dev/null
done
ls "$out"
exit $status
