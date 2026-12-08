#!/usr/bin/env bash
# Runs HeroUITests on its own tvOS simulator against the local test servers (through
# scripts/ui-test.sh) and files each screenshot the tests take in docs/screenshots/hero/,
# scaled to 1920x1080. Needs Jellyfin (test-server/up.sh) and, for the trending test, Seerr
# (test-server/seerr-up.sh); that test skips without Seerr.
set -euo pipefail
cd "$(dirname "$0")/.."
out=docs/screenshots/hero

status=0
ZEN_UI_SIM="${ZEN_UI_SIM:-Zen ATV Hero}" scripts/ui-test.sh -only-testing:ZenMediaUITests/HeroUITests || status=$?

mkdir -p "$out"
for png in build/ui-tests/screenshots/*.png; do
  [[ -e $png ]] && sips -Z 1920 "$png" --out "$out/$(basename "$png")" >/dev/null
done
ls "$out"
exit $status
