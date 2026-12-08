#!/usr/bin/env bash
# How long artwork keeps a person waiting on a first browse of a slow server.
#   scripts/perf-artwork.sh [runs]        # default 3; ARTWORK_DELAY_MS sets the server delay (300)
#  1. Starts the bulk server with the owner's 665 movies (scripts/perf-ui.sh puts it back
#     to 425 on its next run) and, in front of it, scripts/test-server/slow-proxy.py,
#     which holds every image request ARTWORK_DELAY_MS, like a server resizing posters
#     it has never resized.
#  2. Each run: clears the server's resized images, installs a fresh Release build (no
#     artwork on disk) and runs PerfUITests/testFirstBrowseArtwork: a 4 s scroll of the
#     Movies grid, a wait, a 2 s scroll, then the focused movie's details page.
#  3. Reads what the app logs (`artwork` category) and what the proxy saw, per run.
set -euo pipefail
cd "$(dirname "$0")/.."

SIM_NAME="${ZEN_UI_SIM:-Zen ATV UI}"
RUNS=${1:-3}
DELAY_MS=${ARTWORK_DELAY_MS:-300}
PORT=8198
OUT=build/perf-artwork
export BULK_MOVIES=665 TEST_RUNNER_BULK_MOVIES=665
scripts/test-server/bulk-up.sh
while IFS='=' read -r key value; do
  [[ -n "$key" ]] && export "TEST_RUNNER_BULK_$key=$value"
done <scripts/test-server/bulk/.env
export TEST_RUNNER_BULK_JELLYFIN_URL="http://localhost:$PORT"

UDID=$(xcrun simctl list devices available -j |
  python3 -c "import json,sys; print(next((d['udid'] for r in json.load(sys.stdin)['devices'].values() for d in r if d['name']=='$SIM_NAME'), ''))")
if [[ -z "$UDID" ]]; then
  UDID=$(xcrun simctl create "$SIM_NAME" com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-3rd-generation-4K)
fi
xcrun simctl boot "$UDID" 2>/dev/null || true

rm -rf "$OUT"
mkdir -p "$OUT"
xcodegen generate --quiet
BUILD=(-project ZenMedia.xcodeproj -scheme ZenMedia -configuration Release -destination "id=$UDID" -derivedDataPath build/DerivedData)
xcodebuild "${BUILD[@]}" build-for-testing >"$OUT/build.log" 2>&1 || { tail -20 "$OUT/build.log"; exit 1; }
APP=build/DerivedData/Build/Products/Release-appletvsimulator/ZenMedia.app
BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")

proxy=""
trap '[[ -n "$proxy" ]] && kill $proxy 2>/dev/null || true' EXIT
status=0
for run in $(seq "$RUNS"); do
  docker exec zen-jellyfin-bulk rm -rf /cache/images/resized-images
  python3 -I scripts/test-server/slow-proxy.py "$PORT" http://localhost:8197 "$DELAY_MS" "$OUT/proxy-$run.jsonl" & proxy=$!
  for _ in {1..50}; do curl -fsS -o /dev/null "http://localhost:$PORT/health" 2>/dev/null && break; sleep 0.1; done
  xcrun simctl uninstall "$UDID" "$BUNDLE"
  START=$(date "+%Y-%m-%d %H:%M:%S")
  xcodebuild "${BUILD[@]}" -resultBundlePath "$OUT/result-$run.xcresult" test-without-building \
    -only-testing:ZenMediaUITests/PerfUITests/testFirstBrowseArtwork >"$OUT/xcodebuild-$run.log" 2>&1 || status=$?
  grep -E "^Test Case|error:" "$OUT/xcodebuild-$run.log" || true
  xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
    --predicate 'subsystem == "io.github.jackellisw.zenmedia" AND category == "artwork"' >"$OUT/app-$run.log"
  kill $proxy 2>/dev/null || true
  wait $proxy 2>/dev/null || true
  proxy=""
done

python3 -I scripts/perf-artwork-report.py "$OUT" "$RUNS" "$DELAY_MS"
exit $status
