#!/usr/bin/env bash
# Grid-scroll and launch numbers from the simulator. Indicative only: the
# simulator runs on the Mac's CPU and GPU, so the real Apple TV is the judge.
#  1. Starts the 425-movie server and installs a fresh Release build on the UI-test simulator.
#  2. PerfUITests signs in, waits for the full sync and scrolls the Movies grid to the
#     bottom and back (posters from the server), then relaunches and holds Down and Up
#     for 40 s (posters on disk).
#  3. Launches the app 10 times with simctl. XCUITest is not attached for these,
#     because launching under it roughly doubles the time to the first frame.
# The app logs launch stages and, with -frame-log, late frames while the grid scrolls.
set -euo pipefail
cd "$(dirname "$0")/.."

SIM_NAME="${ZEN_UI_SIM:-Zen ATV UI}"
OUT=build/perf
LAUNCHES=10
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
BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
xcrun simctl uninstall "$UDID" "$BUNDLE"
START=$(date "+%Y-%m-%d %H:%M:%S")
status=0
xcodebuild "${BUILD[@]}" -resultBundlePath "$OUT/result.xcresult" test-without-building \
  -only-testing:ZenMediaUITests/PerfUITests/testSyncThenGridScroll >"$OUT/xcodebuild.log" 2>&1 || status=$?
grep -E "^Test Case|error:" "$OUT/xcodebuild.log" || true

LAUNCH_START=$(date "+%Y-%m-%d %H:%M:%S")
for _ in $(seq "$LAUNCHES"); do
  xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
  sleep 1
  xcrun simctl launch "$UDID" "$BUNDLE" >/dev/null
  sleep 3
done
xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true

LOG=(--style compact --predicate 'subsystem == "io.github.jackellisw.zenmedia" AND category IN {"launch", "frames"}')
xcrun simctl spawn "$UDID" log show --start "$START" "${LOG[@]}" >"$OUT/scroll.log"
xcrun simctl spawn "$UDID" log show --start "$LAUNCH_START" "${LOG[@]}" >"$OUT/launch.log"
python3 - "$OUT/scroll.log" "$OUT/launch.log" <<'PY'
import re, statistics, sys
scroll, launch = (open(path).read() for path in sys.argv[1:])

def stage(name):
    return [float(m) for m in re.findall(rf"\] {name} ([0-9.]+) ms after process start", launch)]

def describe(values):
    return (f"median {statistics.median(values):.0f} ms, range {min(values):.0f}-{max(values):.0f} ms, "
            f"{len(values)} launches: " + ", ".join(f"{v:.0f}" for v in values))

main, home = stage("main"), stage("home-ready")
if home:
    print("warm-cache launch, process start to app code:", describe(main))
    print("warm-cache launch, process start to Home rows:", describe(home))
    print("warm-cache launch, app code to Home rows:", describe([h - m for m, h in zip(main, home)]))
else:
    print("no home-ready lines logged")

runs = {}
for pid, *values in re.findall(
        r"ZenMedia\[(\d+):.*grid-scroll ([0-9.]+) s frames (\d+) late (\d+) hitch-ms ([0-9.]+) "
        r"worst-ms ([0-9.]+) distance-pt (\d+)", scroll):
    runs.setdefault(pid, []).append(tuple(map(float, values)))

def report(label, runs):
    if not runs:
        return print(f"{label}: no grid-scroll lines logged")
    seconds, frames, late, hitch, _, distance = (sum(r[i] for r in runs) for i in range(6))
    print(f"{label}: {seconds:.1f} s over {distance / 1000:.0f}k pt, {frames:.0f} frames, {late:.0f} late, "
          f"hitch time {hitch:.0f} ms = {hitch / seconds:.1f} ms/s, worst frame {max(r[4] for r in runs):.0f} ms")

# The sign-in process browsed first (posters from the server, then back up); a new
# process then scrolled with the posters on disk.
processes = list(runs.values())
report("grid scroll, first browse after sign-in", processes[0] if processes else [])
report("grid scroll, later session", processes[1] if len(processes) > 1 else [])
PY
exit $status
