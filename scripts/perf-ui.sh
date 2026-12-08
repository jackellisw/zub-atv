#!/usr/bin/env bash
# Launch and grid-scroll numbers from the simulator. Indicative only: the
# simulator runs on the Mac's CPU and GPU, so the real Apple TV is the judge.
# Starts the 425-movie server, installs a fresh Release build on the UI-test
# simulator, then runs PerfUITests: sign in, full sync, 10 warm-cache launches,
# and 5 rounds of holding Down then Up on the Movies grid under XCTHitchMetric.
set -euo pipefail
cd "$(dirname "$0")/.."

SIM_NAME="${ZEN_UI_SIM:-Zen ATV UI}"
OUT=build/perf
scripts/test-server/bulk-up.sh
while IFS='=' read -r key value; do
  [[ -n "$key" ]] && export "TEST_RUNNER_BULK_$key=$value"
done <scripts/test-server/bulk/.env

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

# Uninstalling clears the account and the cache, so the run starts at setup.
APP=build/DerivedData/Build/Products/Release-appletvsimulator/ZenMedia.app
xcrun simctl uninstall "$UDID" "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")"
START=$(date "+%Y-%m-%d %H:%M:%S")
status=0
xcodebuild "${BUILD[@]}" -resultBundlePath "$OUT/result.xcresult" test-without-building \
  -only-testing:ZenMediaUITests/PerfUITests >"$OUT/xcodebuild.log" 2>&1 || status=$?
grep -E "^Test Case|error:" "$OUT/xcodebuild.log" || true

xcrun simctl spawn "$UDID" log show --start "$START" --style compact \
  --predicate 'subsystem == "io.github.jackellisw.zenmedia" AND category IN {"launch", "frames"}' >"$OUT/app.log"
python3 - "$OUT/app.log" <<'PY'
import re, statistics, sys
log = open(sys.argv[1]).read()

def stage(name):
    return [float(m) for m in re.findall(rf"\] {name} ([0-9.]+) ms after process start", log)]

def describe(values):
    return (f"median {statistics.median(values):.0f} ms, range {min(values):.0f}-{max(values):.0f} ms, "
            f"{len(values)} launches: " + ", ".join(f"{v:.0f}" for v in values))

# The first launch signed in and waited for the first sync, so it is left out;
# the rest opened from the cache.
main, home = stage("main")[1:], stage("home-ready")[1:]
if home:
    print("warm-cache launch, process start to app code:", describe(main))
    print("warm-cache launch, process start to Home rows:", describe(home))
    print("warm-cache launch, app code to Home rows:", describe([h - m for m, h in zip(main, home)]))
else:
    print("no warm-cache home-ready lines logged")

runs = [tuple(map(float, r)) for r in re.findall(
    r"grid-scroll ([0-9.]+) s frames (\d+) late (\d+) hitch-ms ([0-9.]+) worst-ms ([0-9.]+) distance-pt (\d+)", log)]
if runs:
    seconds, frames, late, hitch, _, distance = (sum(r[i] for r in runs) for i in range(6))
    print(f"grid scroll: {seconds:.1f} s scrolling over {distance / 1000:.0f}k pt, {frames:.0f} frames, {late:.0f} late, "
          f"hitch time {hitch:.0f} ms = {hitch / seconds:.1f} ms/s, worst frame {max(r[4] for r in runs):.0f} ms")
else:
    print("no grid-scroll lines logged")
PY
exit $status
