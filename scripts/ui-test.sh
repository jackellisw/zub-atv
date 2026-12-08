#!/usr/bin/env bash
# Runs the UI tests on their own tvOS simulator against the local Jellyfin test
# server (and Emby, when .env.emby exists), then exports the screenshots they take
# to build/ui-tests/screenshots/.
#   scripts/ui-test.sh                                  # every UI test; PerfUITests skips (see scripts/perf-ui.sh)
#   scripts/ui-test.sh -only-testing:ZenMediaUITests/BrowseUITests/testQuickConnectSignIn
# Slow (minutes), so check.sh does not run it.
set -euo pipefail
cd "$(dirname "$0")/.."

SIM_NAME="${ZEN_UI_SIM:-Zen ATV UI}"
ENV_FILE=scripts/test-server/.env
OUT=build/ui-tests
[[ -f "$ENV_FILE" ]] || { echo "no $ENV_FILE; run scripts/test-server/up.sh" >&2; exit 1; }

# xcodebuild hands TEST_RUNNER_<name> to the test process as <name>.
for file in "$ENV_FILE" scripts/test-server/.env.emby; do
  [[ -f "$file" ]] || continue
  while IFS='=' read -r key value; do
    [[ -n "$key" ]] && export "TEST_RUNNER_$key=$value"
  done <"$file"
done

UDID=$(xcrun simctl list devices available -j |
  python3 -c "import json,sys; print(next((d['udid'] for r in json.load(sys.stdin)['devices'].values() for d in r if d['name']=='$SIM_NAME'), ''))")
if [[ -z "$UDID" ]]; then
  UDID=$(xcrun simctl create "$SIM_NAME" com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-3rd-generation-4K)
fi

FILTER=("$@")
[[ ${#FILTER[@]} -eq 0 ]] && FILTER=(-only-testing:ZenMediaUITests)

rm -rf "$OUT"
mkdir -p "$OUT"

# The fake Stremio addon DiscoverUITests installs, unless one already answers. Those tests
# also need Seerr (scripts/test-server/seerr-up.sh) and skip without it.
ADDON=http://127.0.0.1:7010/manifest.json
if ! curl -fsS -o /dev/null "$ADDON" 2>/dev/null; then
  python3 -I scripts/test-server/fake-addon.py >"$OUT/fake-addon.log" 2>&1 & addon=$!
  trap 'kill $addon 2>/dev/null || true' EXIT
  for _ in {1..50}; do curl -fsS -o /dev/null "$ADDON" 2>/dev/null && break; sleep 0.1; done
fi

xcodegen generate --quiet
status=0
xcodebuild -project ZenMedia.xcodeproj -scheme ZenMedia -destination "id=$UDID" \
  -derivedDataPath build/DerivedData -resultBundlePath "$OUT/result.xcresult" \
  test "${FILTER[@]}" >"$OUT/xcodebuild.log" 2>&1 || status=$?
grep -E "^Test Case .*(passed|failed)|error:|Executed [0-9]+ test" "$OUT/xcodebuild.log" | grep -v "^\s*$" || true

# Screenshots, named after their attachment.
xcrun xcresulttool export attachments --path "$OUT/result.xcresult" --output-path "$OUT/attachments" >/dev/null
mkdir -p "$OUT/screenshots"
python3 - "$OUT/attachments" "$OUT/screenshots" <<'PY'
import json, os, re, shutil, sys
src, dst = sys.argv[1:]
for test in json.load(open(os.path.join(src, "manifest.json"))):
    for a in test["attachments"]:
        name = a["suggestedHumanReadableName"].rsplit("_", 2)[0]
        # Only the snapshot("name") screenshots; XCTest's own failure attachments stay in the bundle.
        if not re.fullmatch(r"[a-z0-9-]+", name):
            continue
        shutil.copy(os.path.join(src, a["exportedFileName"]), os.path.join(dst, name + ".png"))
        print("screenshot", os.path.join(dst, name + ".png"))
PY
exit $status
