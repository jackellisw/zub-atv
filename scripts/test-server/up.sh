#!/usr/bin/env bash
# Starts (or reuses) the zen-jellyfin test server and converges it to a ready state:
# wizard done, user zen/zenpass, Movies + Shows libraries scanned, trickplay built.
# Every step reads current server state first, so re-running on a ready server is a fast no-op.
# ZEN_NAME, ZEN_PORT, ZEN_STATE_DIR, ZEN_MEDIA and ZEN_EXPECT_{MOVIES,SERIES,EPISODES} point it at another server (see dv-up.sh).
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
NAME=${ZEN_NAME:-zen-jellyfin}
IMAGE=jellyfin/jellyfin:latest
PORT=${ZEN_PORT:-8096}
URL=http://localhost:$PORT
STATE_DIR=${ZEN_STATE_DIR:-$DIR} # holds config/, cache/ and .env
MEDIA=${ZEN_MEDIA:-$DIR/media}
USER_NAME=zen
PASSWORD=zenpass
EXPECT_MOVIES=${ZEN_EXPECT_MOVIES:-3} EXPECT_SERIES=${ZEN_EXPECT_SERIES:-2} EXPECT_EPISODES=${ZEN_EXPECT_EPISODES:-7}
AUTH_BASE='MediaBrowser Client="zen-test-server", Device="script", DeviceId="zen-test-server", Version="1.0"'
TOKEN=""

log() { echo "[up] $*" >&2; }
die() { echo "[up] error: $*" >&2; exit 1; }

api() { # METHOD PATH [JSON-BODY]
  local auth="$AUTH_BASE"; [[ -n "$TOKEN" ]] && auth="$AUTH_BASE, Token=\"$TOKEN\""
  local args=(-fsS -X "$1" -H "Authorization: $auth" "$URL$2")
  [[ $# -ge 3 ]] && args+=(-H 'Content-Type: application/json' --data "$3")
  curl "${args[@]}"
}
json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }
count() { api GET "/Items?Recursive=true&IncludeItemTypes=$1&Limit=0" | json 'd["TotalRecordCount"]'; }
counts_ok() {
  [[ "$(count Movie)" == "$EXPECT_MOVIES" && "$(count Series)" == "$EXPECT_SERIES" && "$(count Episode)" == "$EXPECT_EPISODES" ]]
}
trickplay_ok() { # every movie and episode has trickplay data
  api GET "/Items?Recursive=true&IncludeItemTypes=Movie,Episode&Fields=Trickplay" |
    json 'all(i.get("Trickplay") for i in d["Items"]) and len(d["Items"]) > 0' | grep -qx True
}
wait_for() { # seconds description command...
  local secs=$1 what=$2; shift 2
  for ((i = 0; i < secs; i++)); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done
  die "timed out after ${secs}s waiting for $what"
}

[[ -d "$MEDIA/Movies" && -d "$MEDIA/Shows" ]] || die "no media; run ./make-media.sh first"

# 1. Container.
mkdir -p "$STATE_DIR/config" "$STATE_DIR/cache"
STATE=missing
docker container inspect "$NAME" >/dev/null 2>&1 && STATE=$(docker container inspect -f '{{.State.Running}}' "$NAME")
case "$STATE" in
  true) ;;
  false) log "starting existing container"; docker start "$NAME" >/dev/null ;;
  missing)
    log "creating container $NAME"
    docker run -d --name "$NAME" -p "$PORT:8096" \
      -v "$STATE_DIR/config:/config" -v "$STATE_DIR/cache:/cache" -v "$MEDIA:/media:ro" \
      "$IMAGE" >/dev/null ;;
esac
wait_for 120 "server health" sh -c "curl -fsS $URL/health | grep -q Healthy"

# 2. Startup wizard.
if [[ "$(api GET /System/Info/Public | json 'd.get("StartupWizardCompleted")')" != True ]]; then
  log "completing startup wizard"
  api POST /Startup/Configuration '{"UICulture":"en-US","MetadataCountryCode":"US","PreferredMetadataLanguage":"en"}'
  api GET /Startup/User >/dev/null
  api POST /Startup/User "{\"Name\":\"$USER_NAME\",\"Password\":\"$PASSWORD\"}"
  api POST /Startup/RemoteAccess '{"EnableRemoteAccess":true,"EnableAutomaticPortMapping":false}'
  api POST /Startup/Complete
fi

# 3. Sign in.
AUTH=$(api POST /Users/AuthenticateByName "{\"Username\":\"$USER_NAME\",\"Pw\":\"$PASSWORD\"}")
TOKEN=$(json 'd["AccessToken"]' <<<"$AUTH")
USER_ID=$(json 'd["User"]["Id"]' <<<"$AUTH")

write_env() {
  cat >"$STATE_DIR/.env.tmp" <<EOF
JELLYFIN_URL=$URL
JELLYFIN_USER=$USER_NAME
JELLYFIN_PASSWORD=$PASSWORD
JELLYFIN_USER_ID=$USER_ID
JELLYFIN_TOKEN=$TOKEN
EOF
  mv "$STATE_DIR/.env.tmp" "$STATE_DIR/.env"
  log "ready at $URL (user $USER_NAME, id $USER_ID); wrote $STATE_DIR/.env"
}

if counts_ok && trickplay_ok; then write_env; exit 0; fi

# 4. Quick Connect.
CONFIG=$(api GET /System/Configuration)
if [[ "$(json 'd.get("QuickConnectAvailable")' <<<"$CONFIG")" != True ]]; then
  log "enabling Quick Connect"
  api POST /System/Configuration "$(json 'json.dumps({**d, "QuickConnectAvailable": True})' <<<"$CONFIG")"
fi

# 5. Libraries, with trickplay extraction during scan.
EXISTING=$(api GET /Library/VirtualFolders | json '"\n".join(f["Name"] for f in d)')
# Online metadata is off so names come only from the NFO files make-media.sh writes;
# Screen Grabber stays on for episode thumbnails.
OPTIONS='{"LibraryOptions":{"Enabled":true,"EnableTrickplayImageExtraction":true,"ExtractTrickplayImagesDuringLibraryScan":true,
  "EnableChapterImageExtraction":false,"EnableRealtimeMonitor":false,"MetadataSavers":[],"EnableInternetProviders":false,
  "TypeOptions":[{"Type":"Movie","MetadataFetchers":[],"ImageFetchers":["Screen Grabber"]},{"Type":"Series","MetadataFetchers":[],"ImageFetchers":[]},
  {"Type":"Season","MetadataFetchers":[],"ImageFetchers":[]},{"Type":"Episode","MetadataFetchers":[],"ImageFetchers":["Screen Grabber"]}],
  "PathInfos":[{"Path":"%s"}]}}'
add_library() { # name collectionType path
  grep -qx "$1" <<<"$EXISTING" && return
  log "creating library $1"
  api POST "/Library/VirtualFolders?name=$1&collectionType=$2&refreshLibrary=false" "$(printf "$OPTIONS" "$3")"
}
add_library Movies movies /media/Movies
add_library Shows tvshows /media/Shows

# 6. Scan, then build trickplay.
task_state() { api GET /ScheduledTasks | json "next(t['State'] for t in d if t['Key']=='$1')"; }
run_task() { # key timeout
  local id; id=$(api GET /ScheduledTasks | json "next(t['Id'] for t in d if t['Key']=='$1')")
  log "running task $1"
  api POST "/ScheduledTasks/Running/$id"
  sleep 2
  for ((i = 0; i < $2; i++)); do [[ "$(task_state "$1")" == Idle ]] && return; sleep 1; done
  die "task $1 still running after $2s"
}
run_task RefreshLibrary 300
wait_for 120 "item counts ($EXPECT_MOVIES movies, $EXPECT_SERIES series, $EXPECT_EPISODES episodes)" counts_ok
run_task RefreshTrickplayImages 600
trickplay_ok || die "trickplay data missing after the trickplay task"

# 7. Seed Next Up: mark each show's first episode played.
api GET "/Items?Recursive=true&IncludeItemTypes=Episode&ParentIndexNumber=1&IndexNumber=1" | json '"\n".join(i["Id"] for i in d["Items"])' |
  while read -r id && [[ -n "$id" ]]; do api POST "/UserPlayedItems/$id?userId=$USER_ID" >/dev/null; done

write_env
