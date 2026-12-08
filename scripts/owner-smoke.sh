#!/usr/bin/env bash
# Read-only smoke against the owner's own Jellyfin, on a simulator of its own.
#   scripts/owner-smoke.sh /path/to/owner.env    # OWNER_JELLYFIN_URL, _USER, _PASSWORD
#  1. Creates the "Zen ATV Owner" simulator and builds Release for testing.
#  2. OwnerSmokeUITests signs in once, waits for the first full sync, browses Home, the
#     Movies and Shows grids and one details page of each, and scrolls the Movies grid
#     with -frame-log. It never plays, marks watched, signs out or changes settings.
#  3. Reads the cache's counts, then launches the app 5 times with simctl (warm cache).
#  4. Copies the screenshots to docs/screenshots/owner-smoke/ and deletes the simulator.
# Simulator numbers are indicative only; the real Apple TV is the judge.
set -euo pipefail
cd "$(dirname "$0")/.."

OWNER_ENV=$(cd "$(dirname "${1:?usage: scripts/owner-smoke.sh /path/to/owner.env}")" && pwd)/$(basename "$1")
[[ -f "$OWNER_ENV" ]] || { echo "no $OWNER_ENV" >&2; exit 1; }
# The test reads the file itself; only its path goes through the environment.
export TEST_RUNNER_ZEN_OWNER_ENV="$OWNER_ENV"

OUT=build/owner-smoke
SHOTS=docs/screenshots/owner-smoke
LAUNCHES=5
UDID=$(xcrun simctl create "Zen ATV Owner" com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-3rd-generation-4K)
trap 'xcrun simctl shutdown "$UDID" 2>/dev/null || true; xcrun simctl delete "$UDID"' EXIT
xcrun simctl boot "$UDID"

rm -rf "$OUT"
mkdir -p "$OUT"
xcodegen generate --quiet
BUILD=(-project ZenMedia.xcodeproj -scheme ZenMedia -configuration Release -destination "id=$UDID" -derivedDataPath build/DerivedData)
xcodebuild "${BUILD[@]}" build-for-testing >"$OUT/build.log" 2>&1 || { tail -20 "$OUT/build.log"; exit 1; }
APP=build/DerivedData/Build/Products/Release-appletvsimulator/ZenMedia.app
BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")

START=$(date "+%Y-%m-%d %H:%M:%S"); START_UTC=$(date -u "+%Y-%m-%d %H:%M:%S")
status=0
xcodebuild "${BUILD[@]}" -resultBundlePath "$OUT/result.xcresult" test-without-building \
  -only-testing:ZenMediaUITests/OwnerSmokeUITests >"$OUT/xcodebuild.log" 2>&1 || status=$?
grep -E "^Test Case|error:|owner-smoke:" "$OUT/xcodebuild.log" || true

# What the cache holds after the first sync.
DB=$(find "$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)/Library/Caches" -name library.sqlite | head -1)
sqlite3 "$DB" "SELECT 'synced ' || key || ' ' || datetime(value, 'unixepoch') FROM meta WHERE key != 'schema_version'"
echo "test started $START_UTC UTC"
echo "cache: $(sqlite3 "$DB" "SELECT group_concat(kind || ' ' || n, ', ') FROM (SELECT kind, count(*) n FROM items GROUP BY kind)")"

LAUNCH_START=$(date "+%Y-%m-%d %H:%M:%S")
for _ in $(seq "$LAUNCHES"); do
  xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
  sleep 1
  xcrun simctl launch "$UDID" "$BUNDLE" >/dev/null
  sleep 4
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

processes = list(runs.values())
report("grid scroll, first browse after sign-in", processes[0] if processes else [])
report("grid scroll, later session", processes[1] if len(processes) > 1 else [])
PY

# Screenshots, named after their attachment.
xcrun xcresulttool export attachments --path "$OUT/result.xcresult" --output-path "$OUT/attachments" >/dev/null
mkdir -p "$SHOTS"
python3 - "$OUT/attachments" "$SHOTS" <<'PY'
import json, os, re, shutil, sys
src, dst = sys.argv[1:]
for test in json.load(open(os.path.join(src, "manifest.json"))):
    for a in test["attachments"]:
        name = a["suggestedHumanReadableName"].rsplit("_", 2)[0]
        if not re.fullmatch(r"[a-z0-9-]+", name):
            continue
        shutil.copy(os.path.join(src, a["exportedFileName"]), os.path.join(dst, name + ".png"))
        print("screenshot", os.path.join(dst, name + ".png"))
PY
exit $status
