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
EXPECT_MOVIES=${ZEN_EXPECT_MOVIES:-3} EXPECT_SERIES=${ZEN_EXPECT_SERIES:-3} EXPECT_EPISODES=${ZEN_EXPECT_EPISODES:-24}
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

# 3. Sign in. The token an env file already holds is kept while it works: signing in again
# from the same device id ends it, and test runs in other checkouts may be using it.
sign_in() { # user env-file device-id; prints "token user-id"
  local token
  token=$(sed -n 's/^JELLYFIN_TOKEN=//p' "$2" 2>/dev/null || true)
  if [[ -n "$token" ]] && TOKEN=$token api GET /Users/Me >/dev/null 2>&1; then
    echo "$token $(TOKEN=$token api GET /Users/Me | json 'd["Id"]')"
    return
  fi
  curl -fsS -X POST -H 'Content-Type: application/json' \
    -H "Authorization: MediaBrowser Client=\"zen-test-server\", Device=\"script\", DeviceId=\"$3\", Version=\"1.0\"" \
    "$URL/Users/AuthenticateByName" --data "{\"Username\":\"$1\",\"Pw\":\"$PASSWORD\"}" |
    json 'd["AccessToken"] + " " + d["User"]["Id"]'
}
read -r TOKEN USER_ID < <(sign_in "$USER_NAME" "$STATE_DIR/.env" zen-test-server)
[[ -n "$TOKEN" ]] || die "could not sign in as $USER_NAME"
read -r SERVER_ID SERVER_NAME < <(api GET /System/Info/Public | json 'd["Id"] + " " + d["ServerName"]')

seed_next_up() { # user-id: each show's first episode played
  api GET "/Items?userId=$1&Recursive=true&IncludeItemTypes=Episode&ParentIndexNumber=1&IndexNumber=1&IsPlayed=false" |
    json '"\n".join(i["Id"] for i in d["Items"])' |
    while read -r id && [[ -n "$id" ]]; do api POST "/UserPlayedItems/$id?userId=$1" >/dev/null; done
}

write_env() { # file user user-id token
  cat >"$1.tmp" <<EOF
JELLYFIN_URL=$URL
JELLYFIN_USER=$2
JELLYFIN_PASSWORD=$PASSWORD
JELLYFIN_USER_ID=$3
JELLYFIN_TOKEN=$4
JELLYFIN_SERVER_ID=$SERVER_ID
JELLYFIN_SERVER_NAME=$SERVER_NAME
EOF
  mv "$1.tmp" "$1"
}

# UI test workers: users zen-w1..zen-wN (ZEN_WORKERS, default 8) with zen's password and Next Up
# seed, each in .env.wN, so UI tests running in parallel never share watched state.
WORKERS=${ZEN_WORKERS:-8}
finish() {
  local users token id
  users=$(api GET /Users | json '"\n".join(u["Name"] for u in d)')
  for ((n = 1; n <= WORKERS; n++)); do
    grep -qx "zen-w$n" <<<"$users" ||
      { log "creating user zen-w$n"; api POST /Users/New "{\"Name\":\"zen-w$n\",\"Password\":\"$PASSWORD\"}" >/dev/null; }
    read -r token id < <(sign_in "zen-w$n" "$STATE_DIR/.env.w$n" "zen-test-server-w$n")
    seed_next_up "$id"
    write_env "$STATE_DIR/.env.w$n" "zen-w$n" "$id" "$token"
  done
  write_env "$STATE_DIR/.env" "$USER_NAME" "$USER_ID" "$TOKEN"
  log "ready at $URL (user $USER_NAME, id $USER_ID; workers zen-w1..zen-w$WORKERS); wrote $STATE_DIR/.env and .env.w1..w$WORKERS"
}

if counts_ok && trickplay_ok; then finish; exit 0; fi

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
  # shellcheck disable=SC2059 # OPTIONS is the format, with %s for the path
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

# 7. Seed Next Up.
seed_next_up "$USER_ID"

finish
