#!/usr/bin/env bash
# Starts (or reuses) the zen-emby test server and converges it to a ready state:
# wizard done, user zen/zenpass, Movies + Shows libraries scanned, Next Up seeded.
# It serves the same media folder as zen-jellyfin, read-only from the main checkout.
# ZEN_NAME, ZEN_PORT, ZEN_STATE_DIR and ZEN_MEDIA point it at another server, as for up.sh.
# Every step reads current server state first, so re-running on a ready server is a fast no-op.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
NAME=${ZEN_NAME:-zen-emby}
IMAGE=emby/embyserver:latest
PORT=${ZEN_PORT:-8097}
URL=http://localhost:$PORT
STATE_DIR=${ZEN_STATE_DIR:-$DIR} # holds emby-config/ and .env.emby
USER_NAME=zen
PASSWORD=zenpass
EXPECT_MOVIES=3 EXPECT_SERIES=3 EXPECT_EPISODES=24
# Worktrees share one generated media folder, the one in the main checkout.
MEDIA=${ZEN_MEDIA:-"$(git -C "$DIR" worktree list --porcelain | sed -n '1s/^worktree //p')/scripts/test-server/media"}
AUTH_BASE='MediaBrowser Client="zen-test-server", Device="script", DeviceId="zen-test-server", Version="1.0"'
TOKEN=""

log() { echo "[emby-up] $*" >&2; }
die() { echo "[emby-up] error: $*" >&2; exit 1; }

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
wait_for() { # seconds description command...
  local secs=$1 what=$2; shift 2
  for ((i = 0; i < secs; i++)); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done
  die "timed out after ${secs}s waiting for $what"
}

[[ -d "$MEDIA/Movies" && -d "$MEDIA/Shows" ]] || die "no media at $MEDIA; run make-media.sh in the main checkout first"

# 1. Container.
mkdir -p "$STATE_DIR/emby-config"
STATE=missing
docker container inspect "$NAME" >/dev/null 2>&1 && STATE=$(docker container inspect -f '{{.State.Running}}' "$NAME")
case "$STATE" in
  true) ;;
  false) log "starting existing container"; docker start "$NAME" >/dev/null ;;
  missing)
    log "creating container $NAME"
    docker run -d --name "$NAME" -p "$PORT:8096" \
      -v "$STATE_DIR/emby-config:/config" -v "$MEDIA:/media:ro" \
      "$IMAGE" >/dev/null ;;
esac
wait_for 120 "server info" curl -fsS "$URL/System/Info/Public"

# 2. Startup wizard. Emby's public info has no completion flag; the wizard endpoints
# answer without a token only until the wizard is done.
if curl -fsS "$URL/Startup/User" >/dev/null 2>&1; then
  log "completing startup wizard"
  api POST /Startup/Configuration '{"UICulture":"en-US","MetadataCountryCode":"US","PreferredMetadataLanguage":"en"}'
  api POST /Startup/User "{\"Name\":\"$USER_NAME\",\"Password\":\"$PASSWORD\"}" >/dev/null
  api POST /Startup/Complete
fi

# 3. Sign in.
AUTH=$(api POST /Users/AuthenticateByName "{\"Username\":\"$USER_NAME\",\"Pw\":\"$PASSWORD\"}")
TOKEN=$(json 'd["AccessToken"]' <<<"$AUTH")
USER_ID=$(json 'd["User"]["Id"]' <<<"$AUTH")

write_env() {
  cat >"$STATE_DIR/.env.emby.tmp" <<EOF
EMBY_URL=$URL
EMBY_USER=$USER_NAME
EMBY_PASSWORD=$PASSWORD
EMBY_USER_ID=$USER_ID
EMBY_TOKEN=$TOKEN
EOF
  mv "$STATE_DIR/.env.emby.tmp" "$STATE_DIR/.env.emby"
  log "ready at $URL (Emby $(api GET /System/Info/Public | json 'd["Version"]'), user $USER_NAME, id $USER_ID); wrote $STATE_DIR/.env.emby"
}

if counts_ok; then write_env; exit 0; fi

# 4. Libraries. Online fetchers are off so names come only from the NFO files make-media.sh
# writes, and Image Capture grabs episode stills. Resume points are kept from the first second,
# because every test file is short. Intro detection is off, since the episodes share no intro.
EXISTING=$(api GET /Library/VirtualFolders/Query | json '"\n".join(f["Name"] for f in d["Items"])')
OPTIONS='{"EnableRealtimeMonitor":false,"EnableMarkerDetection":false,"EnableMarkerDetectionDuringLibraryScan":false,
  "EnableChapterImageExtraction":false,"MetadataSavers":[],"MinResumeDurationSeconds":0,
  "TypeOptions":[{"Type":"Movie","MetadataFetchers":[],"ImageFetchers":["Image Capture"]},{"Type":"Series","MetadataFetchers":[],"ImageFetchers":[]},
  {"Type":"Season","MetadataFetchers":[],"ImageFetchers":[]},{"Type":"Episode","MetadataFetchers":[],"ImageFetchers":["Image Capture"]}]}'
add_library() { # name collectionType path
  grep -qx "$1" <<<"$EXISTING" && return
  log "creating library $1"
  api POST /Library/VirtualFolders \
    "{\"Name\":\"$1\",\"CollectionType\":\"$2\",\"RefreshLibrary\":false,\"Paths\":[\"$3\"],\"LibraryOptions\":$OPTIONS}" >/dev/null
}
add_library Movies movies /media/Movies
add_library Shows tvshows /media/Shows

# 5. Scan, and wait until the scan task is idle again so media streams and chapters are probed.
task_state() { api GET /ScheduledTasks | json "next(t['State'] for t in d if t.get('Key')=='RefreshLibrary')"; }
log "scanning"
api POST /Library/Refresh
sleep 2
for ((i = 0; ; i++)); do [[ "$(task_state)" == Idle ]] && break; ((i < 300)) || die "library scan still running after 300s"; sleep 1; done
wait_for 120 "item counts ($EXPECT_MOVIES movies, $EXPECT_SERIES series, $EXPECT_EPISODES episodes)" counts_ok

# 6. Seed Next Up: mark each show's first episode played. Emby's /Items ignores IndexNumber, so filter here.
api GET "/Items?Recursive=true&IncludeItemTypes=Episode&ParentIndexNumber=1" |
  json '"\n".join(i["Id"] for i in d["Items"] if i.get("IndexNumber") == 1)' |
  while read -r id; do api POST "/Users/$USER_ID/PlayedItems/$id" >/dev/null; done

write_env
