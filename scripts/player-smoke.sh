#!/usr/bin/env bash
# Plays one test-server media file in the tvOS simulator through the -ZenPlayURL debug
# entry, or one Jellyfin item through -ZenPlayItem, then saves the player log and
# screenshots. Build the app first (scripts/check.sh).
#
#   scripts/player-smoke.sh <out-dir> <path under scripts/test-server/media> [launch args...]
#   scripts/player-smoke.sh <out-dir> item:<movie or episode name> [launch args...]
#
# An item signs in to the test server with the credentials in scripts/test-server/.env (ZEN_ENV
# names another, such as scripts/test-server/dv-state/.env for the Dolby Vision server),
# passed to the app as SIMCTL_CHILD_ environment variables.
#
# <out-dir>/engine.log  the ZenPlayer log: load milestones, seek times, a stats line a second
# <out-dir>/playing.png two seconds after the first frame
# <out-dir>/seek-N.png  1.5 seconds after seek N lands (seeks come from -ZenPlaySeeks)
# ZEN_COLD=1 clears mpv's shader cache first, to time a first play after install.
set -euo pipefail
cd "$(dirname "$0")/.."
out=$1 file=$2
shift 2
sim=${ZEN_SIM:-Zen ATV 4K}
media=${ZEN_MEDIA:-scripts/test-server/media}
port=${ZEN_PORT:-8765}
app=build/DerivedData/Build/Products/Debug-appletvsimulator/ZenMedia.app
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")

seeks=0
args=("$@")
for i in "${!args[@]}"; do
  if [[ ${args[$i]} == -ZenPlaySeeks ]]; then seeks=$(tr ',' '\n' <<<"${args[$((i + 1))]}" | grep -c .); fi
done

mkdir -p "$out"
xcrun simctl boot "$sim" 2>/dev/null || true
xcrun simctl bootstatus "$sim" -b >/dev/null
xcrun simctl install "$sim" "$app"
xcrun simctl terminate "$sim" "$bundle" 2>/dev/null || true
if [[ ${ZEN_COLD:-} == 1 ]]; then # drop libplacebo's shader cache to time a first play after install
  rm -rf "$(xcrun simctl get_app_container "$sim" "$bundle" data)/Library/Caches/mpv-shaders"
fi

server=
xcrun simctl spawn "$sim" log stream --level info --style compact --predicate 'subsystem == "ZenPlayer"' >"$out/engine.log" 2>&1 & logger=$!
trap 'kill $server $logger 2>/dev/null; xcrun simctl terminate "$sim" "$bundle" 2>/dev/null || true' EXIT

if [[ $file == item:* ]]; then
  while IFS='=' read -r key value; do
    [[ $key == JELLYFIN_* ]] && export "SIMCTL_CHILD_$key=$value"
  done <"${ZEN_ENV:-scripts/test-server/.env}"
  xcrun simctl launch "$sim" "$bundle" -ZenPlayItem "${file#item:}" "$@"
else
  python3 -I scripts/serve-media.py "$media" "$port" & server=$!
  url="http://127.0.0.1:$port/$(python3 -I -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$file")"
  for _ in $(seq 1 50); do
    kill -0 $server 2>/dev/null || { echo "player-smoke: media server exited (port $port busy?)" >&2; exit 1; }
    [[ $(curl -s -o /dev/null -w '%{http_code}' -r 0-0 "$url") == 206 ]] && break
    sleep 0.1
  done
  xcrun simctl launch "$sim" "$bundle" -ZenPlayURL "$url" "$@"
fi

wait_for() { # pattern, count
  for _ in $(seq 1 300); do
    (($(grep -c -- "$1" "$out/engine.log" || true) >= ${2:-1})) && return 0
    grep -q "debug play failed\|debug play timed out" "$out/engine.log" && break
    sleep 0.1
  done
  echo "player-smoke: no '$1' in the log" >&2
  return 1
}

wait_for "first frame"
sleep 2
xcrun simctl io "$sim" screenshot "$out/playing.png" >/dev/null
for ((n = 1; n <= seeks; n++)); do
  wait_for "seek done" "$n"
  sleep 1.5
  xcrun simctl io "$sim" screenshot "$out/seek-$n.png" >/dev/null
done
sleep 1
grep -E "after load|seek to|seek done|failed|rejected|\[(vo|ao|cd|vd)" "$out/engine.log" | sed -E 's/^[0-9-]+ //' || true
grep "stats state" "$out/engine.log" | tail -n 1 | sed -E 's/^[0-9-]+ //'
