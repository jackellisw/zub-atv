#!/usr/bin/env bash
# Runs ThemeUITests (through scripts/ui-test.sh) against the local test servers and files each
# screenshot in docs/screenshots/themes/<preset>/, scaled to 1920x1080: the test names them
# <preset>-<screen>, so netflix-home.png lands at netflix/home.png. Needs Jellyfin
# (test-server/up.sh) and Seerr (test-server/seerr-up.sh); the tests skip without Seerr.
set -euo pipefail
cd "$(dirname "$0")/.."
out=docs/screenshots/themes

status=0
scripts/ui-test.sh ThemeUITests || status=$?

for png in build/ui-tests/screenshots/*.png; do
  [[ -e $png ]] || continue
  name=$(basename "$png" .png)
  mkdir -p "$out/${name%%-*}"
  sips -Z 1920 "$png" --out "$out/${name%%-*}/${name#*-}.png" >/dev/null
done
find "$out" -name '*.png' | sort
exit $status
