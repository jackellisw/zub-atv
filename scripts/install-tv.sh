#!/usr/bin/env bash
# Builds Zen Media (Release) and installs it on the paired Apple TV, then launches it.
# Rerun it whenever the free-account install expires (every 7 days).
#
# Needs, once: Xcode signed in to your Apple account (Settings > Accounts), and the
# Apple TV paired with this Mac (Xcode > Window > Devices and Simulators).
# The team id is read from Config/Local.xcconfig, or found from Xcode's accounts and
# written there. Override with DEVELOPMENT_TEAM=XXXXXXXXXX.
set -euo pipefail
cd "$(dirname "$0")/.."

device_json=$(mktemp)
trap 'rm -f "$device_json"' EXIT
xcrun devicectl list devices --json-output "$device_json" >/dev/null
read -r udid name < <(python3 - "$device_json" <<'EOF'
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
tvs = [d for d in devices
       if d.get("hardwareProperties", {}).get("platform") == "tvOS"
       and d.get("hardwareProperties", {}).get("reality") == "physical"]
if not tvs:
    sys.exit("No paired Apple TV found. Pair it in Xcode > Window > Devices and Simulators.")
d = tvs[0]
print(d["hardwareProperties"]["udid"], d["deviceProperties"].get("name", "Apple TV"))
EOF
)
echo "Apple TV: $name ($udid)"

team=${DEVELOPMENT_TEAM:-}
if [[ -z $team && -f Config/Local.xcconfig ]]; then
  team=$(sed -n 's/^DEVELOPMENT_TEAM *= *\([A-Z0-9]*\).*/\1/p' Config/Local.xcconfig | head -n 1)
fi
if [[ -z $team ]]; then
  team=$(defaults export com.apple.dt.Xcode - 2>/dev/null | python3 -c '
import plistlib, sys
prefs = plistlib.loads(sys.stdin.buffer.read())
teams = [t for ts in prefs.get("IDEProvisioningTeamByIdentifier", {}).values() for t in ts]
print(teams[0]["teamID"] if teams else "")' || true)
  [[ -n $team ]] || { echo "No team found. Sign in to Xcode > Settings > Accounts first." >&2; exit 1; }
  touch Config/Local.xcconfig
  grep -q '^DEVELOPMENT_TEAM' Config/Local.xcconfig || echo "DEVELOPMENT_TEAM = $team" >> Config/Local.xcconfig
fi
echo "Team: $team"

xcodegen generate --quiet
xcodebuild -project ZenMedia.xcodeproj -scheme ZenMedia -configuration Release \
  -destination "platform=tvOS,id=$udid" -derivedDataPath build/Device \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  DEVELOPMENT_TEAM="$team" build -quiet

app=build/Device/Build/Products/Release-appletvos/ZenMedia.app
xcrun devicectl device install app --device "$udid" "$app"
bundle=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Info.plist")
xcrun devicectl device process launch --device "$udid" "$bundle" >/dev/null
echo "Installed and launched $bundle on $name."
