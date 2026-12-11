#!/usr/bin/env bash
# Starts (or reuses) the zen-seerr test server and links it to the zen-jellyfin server
# from ./up.sh through Seerr's own setup API: Jellyfin admin zen/zenpass becomes Seerr's
# admin, both libraries are enabled, setup is marked done and fake-arr.py is added as its
# Radarr and Sonarr. Re-running on a ready server only checks that sign-in works. Seerr fetches TMDB data itself, so it needs internet.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
NAME=zen-seerr
IMAGE=ghcr.io/seerr-team/seerr:v3.5.2
URL=http://localhost:5055
# Seerr runs in Docker, so it reaches the Jellyfin container through the host's published port.
JELLYFIN_HOST=host.docker.internal
JELLYFIN_PORT=8096
USER_NAME=zen
PASSWORD=zenpass
JAR="$(mktemp)"
trap 'rm -f "$JAR"' EXIT

log() { echo "[seerr-up] $*" >&2; }
die() { echo "[seerr-up] error: $*" >&2; exit 1; }

api() { # METHOD PATH [JSON-BODY]
  local args=(-fsS -X "$1" -b "$JAR" -c "$JAR" "$URL/api/v1$2")
  [[ $# -ge 3 ]] && args+=(-H 'Content-Type: application/json' --data "$3")
  curl "${args[@]}"
}
json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }
wait_for() { # seconds description command...
  local secs=$1 what=$2; shift 2
  for ((i = 0; i < secs; i++)); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done
  die "timed out after ${secs}s waiting for $what"
}

curl -fsS http://localhost:$JELLYFIN_PORT/health >/dev/null 2>&1 || die "Jellyfin is not up; run ./up.sh first"

# 1. Container.
mkdir -p "$DIR/seerr-config"
STATE=missing
docker container inspect "$NAME" >/dev/null 2>&1 && STATE=$(docker container inspect -f '{{.State.Running}}' "$NAME")
case "$STATE" in
  true) ;;
  false) log "starting existing container"; docker start "$NAME" >/dev/null ;;
  missing)
    log "creating container $NAME"
    docker run -d --name "$NAME" -p 5055:5055 -e TZ=UTC --add-host host.docker.internal:host-gateway \
      -v "$DIR/seerr-config:/app/config" "$IMAGE" >/dev/null ;;
esac
wait_for 120 "Seerr status" curl -fsS "$URL/api/v1/status"

# 2. Link Jellyfin and create the admin. The first Jellyfin sign-in with a hostname is
# Seerr's setup step; once a hostname is stored Seerr refuses one, so later runs send none.
PUBLIC=$(api GET /settings/public)
if [[ "$(json 'd["mediaServerType"]' <<<"$PUBLIC")" == 4 ]]; then
  log "linking Jellyfin at $JELLYFIN_HOST:$JELLYFIN_PORT"
  api POST /auth/jellyfin "{\"username\":\"$USER_NAME\",\"password\":\"$PASSWORD\",\"hostname\":\"$JELLYFIN_HOST\",
    \"port\":$JELLYFIN_PORT,\"urlBase\":\"\",\"useSsl\":false,\"email\":\"$USER_NAME@example.com\",\"serverType\":2}" >/dev/null
else
  api POST /auth/jellyfin "{\"username\":\"$USER_NAME\",\"password\":\"$PASSWORD\"}" >/dev/null
fi

# 3. Libraries: sync the list from Jellyfin, enable each one, then start a scan.
if [[ "$(json 'd["initialized"]' <<<"$PUBLIC")" != True ]]; then
  api POST /settings/jellyfin/library/sync | json '"\n".join(l["id"] for l in d if not l["enabled"])' |
    while read -r id; do api PUT "/settings/jellyfin/library/$id" '{"enabled":true}' >/dev/null; done
  api POST /settings/jellyfin/sync '{"start":true}' >/dev/null
  # 4. Mark setup done, which unlocks discover, search and requests for every user.
  log "finishing setup"
  api POST /settings/initialize >/dev/null
fi

# 5. A Radarr and a Sonarr, both fake-arr.py (which ui-test.sh starts), so the request sheet has
# quality profiles and root folders to offer. Seerr saves them without calling them.
ARR='"hostname":"host.docker.internal","port":7020,"apiKey":"zen","useSsl":false,"tags":[],"is4k":false,
  "isDefault":true,"syncEnabled":false,"preventSearch":true,"tagRequests":false,"overrideRule":[]'
if [[ "$(api GET /settings/radarr | json 'len(d)')" == 0 ]]; then
  log "adding the fake Radarr"
  api POST /settings/radarr "{$ARR,\"name\":\"Zen Test Radarr\",\"baseUrl\":\"/radarr\",\"activeProfileId\":4,
    \"activeProfileName\":\"HD-1080p\",\"activeDirectory\":\"/data/movies\",\"minimumAvailability\":\"released\"}" >/dev/null
fi
if [[ "$(api GET /settings/sonarr | json 'len(d)')" == 0 ]]; then
  log "adding the fake Sonarr"
  api POST /settings/sonarr "{$ARR,\"name\":\"Zen Test Sonarr\",\"baseUrl\":\"/sonarr\",\"activeProfileId\":6,
    \"activeProfileName\":\"HD - 720p/1080p\",\"activeDirectory\":\"/data/tv\",\"activeAnimeProfileId\":4,
    \"activeAnimeProfileName\":\"HD-1080p\",\"activeAnimeDirectory\":\"/data/anime\",\"animeTags\":[],
    \"seriesType\":\"standard\",\"animeSeriesType\":\"anime\",\"enableSeasonFolders\":true,\"monitorNewItems\":\"all\"}" >/dev/null
fi

api GET /auth/me | json 'd["permissions"]' >/dev/null
VERSION=$(api GET /status | json 'd["version"]')
log "ready at $URL (Seerr $VERSION, admin $USER_NAME)"
