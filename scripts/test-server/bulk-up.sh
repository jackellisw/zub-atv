#!/usr/bin/env bash
# A second Jellyfin (zen-jellyfin-bulk, http://localhost:8197) with one Movies library of
# 425 titles (BULK_MOVIES sets another count), for grid and launch measurements. It leaves the
# main test server and its counts alone. Media, config and .env live in bulk/ (gitignored).
# Idempotent: on a ready server it only signs in and rewrites bulk/.env.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)/bulk"
NAME=zen-jellyfin-bulk
URL=http://localhost:8197
USER_NAME=zen PASSWORD=zenpass
COUNT=${BULK_MOVIES:-425}
FFMPEG="${FFMPEG:-$(command -v ffmpeg || echo /opt/homebrew/bin/ffmpeg)}"
AUTH_BASE='MediaBrowser Client="zen-test-server", Device="script", DeviceId="zen-test-server-bulk", Version="1.0"'
TOKEN=""

log() { echo "[bulk] $*" >&2; }
die() { echo "[bulk] error: $*" >&2; exit 1; }
api() { # METHOD PATH [JSON-BODY]
  local auth="$AUTH_BASE"; [[ -n "$TOKEN" ]] && auth="$AUTH_BASE, Token=\"$TOKEN\""
  local args=(-fsS -X "$1" -H "Authorization: $auth" "$URL$2")
  [[ $# -ge 3 ]] && args+=(-H 'Content-Type: application/json' --data "$3")
  curl "${args[@]}"
}
json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }
movies() { api GET "/Items?Recursive=true&IncludeItemTypes=Movie&Limit=0${1:-}" | json 'd["TotalRecordCount"]'; }
wait_for() { # seconds description command...
  local secs=$1 what=$2; shift 2
  for ((i = 0; i < secs; i++)); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done
  die "timed out after ${secs}s waiting for $what"
}

# 1. Media: one tiny video, backdrop and logo hard-linked under every title, a distinct
#    poster each, and an NFO with a made-up title, year and date added, so name and date
#    sorts differ.
MEDIA="$DIR/media/Movies"
REGENERATED=false
if [[ ! -f "$DIR/media/.done-$COUNT-art" ]]; then
  log "generating $COUNT movies"
  rm -rf "${DIR:?}/media" && mkdir -p "$MEDIA" "$DIR/tmp"
  "$FFMPEG" -hide_banner -loglevel error -y -f lavfi -i "testsrc2=s=320x180:r=24:d=2" \
    -c:v libx264 -preset ultrafast -crf 40 -pix_fmt yuv420p "$DIR/tmp/tiny.mkv"
  "$FFMPEG" -hide_banner -loglevel error -y -f lavfi -i "testsrc2=s=1920x1080:d=1" -frames:v 1 -q:v 4 "$DIR/tmp/backdrop.jpg"
  "$FFMPEG" -hide_banner -loglevel error -y -f lavfi -i "testsrc2=s=800x240:d=1" -frames:v 1 "$DIR/tmp/logo.png"
  "$FFMPEG" -hide_banner -loglevel error -y -f lavfi -i "testsrc2=s=1000x1500:r=1:d=$COUNT,hue=h=t*37:s=1.4" \
    -q:v 4 "$DIR/tmp/poster-%04d.jpg"
  python3 - "$MEDIA" "$DIR/tmp" "$COUNT" <<'PY'
import os, random, sys
media, tmp, count = sys.argv[1], sys.argv[2], int(sys.argv[3])
rng = random.Random(425)
first = "Amber Broken Silent Crimson Distant Electric Frozen Golden Hidden Iron Last Lucky Midnight Northern Paper Quiet Restless Scarlet Secret Silver Stolen Velvet Wild Winter".split()
second = "Harbor Kingdom Signal Garden Horizon River Empire Station Letters Circus Theory Frontier Island Machine Orchard Passage Republic Summer Tides Valley Witness Window Engine Season".split()
titles = set()
while len(titles) < count:
    titles.add(f"{rng.choice(first)} {rng.choice(second)}" + ("" if rng.random() < 0.7 else f" {rng.randint(2, 4)}"))
for n, title in enumerate(sorted(titles, key=lambda _: rng.random()), start=1):
    year = rng.randint(1970, 2026)
    folder = os.path.join(media, f"{title} ({year})")
    os.makedirs(folder)
    os.link(os.path.join(tmp, "tiny.mkv"), os.path.join(folder, f"{title} ({year}).mkv"))
    os.link(os.path.join(tmp, "backdrop.jpg"), os.path.join(folder, "backdrop.jpg"))
    os.link(os.path.join(tmp, "logo.png"), os.path.join(folder, "logo.png"))
    os.rename(os.path.join(tmp, f"poster-{n:04d}.jpg"), os.path.join(folder, "poster.jpg"))
    added = f"20{rng.randint(15, 26)}-{rng.randint(1, 12):02d}-{rng.randint(1, 28):02d} 12:00:00"
    with open(os.path.join(folder, "movie.nfo"), "w") as f:
        f.write(f'<?xml version="1.0" encoding="UTF-8"?>\n<movie><title>{title}</title><year>{year}</year>'
                f"<premiered>{year}-01-01</premiered><dateadded>{added}</dateadded>"
                f"<rating>{rng.uniform(4, 9):.1f}</rating><mpaa>PG-13</mpaa>"
                f"<plot>Bulk fixture {n} of {count}: {title}.</plot></movie>\n")
PY
  rm -rf "$DIR/tmp"
  touch "$DIR/media/.done-$COUNT-art"
  REGENERATED=true
fi

# 2. Container.
mkdir -p "$DIR/config" "$DIR/cache"
STATE=missing
docker container inspect "$NAME" >/dev/null 2>&1 && STATE=$(docker container inspect -f '{{.State.Running}}' "$NAME")
# A container made from another checkout (often a deleted agent worktree) mounts that
# checkout's folders; recreate it from this one.
if [[ $STATE != missing ]] && ! docker container inspect -f '{{range .Mounts}}{{.Source}} {{end}}' "$NAME" | grep -qF "$DIR/media"; then
  log "container $NAME mounts another checkout; recreating it from this one"
  docker rm -f "$NAME" >/dev/null
  STATE=missing
fi
case "$STATE" in
  # A running container still sees the media folder it was started with.
  true) if $REGENERATED; then log "restarting container for the new media"; docker restart "$NAME" >/dev/null; fi ;;
  false) log "starting existing container"; docker start "$NAME" >/dev/null ;;
  missing)
    log "creating container $NAME"
    docker run -d --name "$NAME" -p 8197:8096 \
      -v "$DIR/config:/config" -v "$DIR/cache:/cache" -v "$DIR/media:/media:ro" \
      jellyfin/jellyfin:latest >/dev/null ;;
esac
wait_for 120 "server health" sh -c "curl -fsS $URL/health | grep -q Healthy"

# 3. Wizard and sign-in.
if [[ "$(api GET /System/Info/Public | json 'd.get("StartupWizardCompleted")')" != True ]]; then
  log "completing startup wizard"
  api POST /Startup/Configuration '{"UICulture":"en-US","MetadataCountryCode":"US","PreferredMetadataLanguage":"en"}'
  api GET /Startup/User >/dev/null
  api POST /Startup/User "{\"Name\":\"$USER_NAME\",\"Password\":\"$PASSWORD\"}"
  api POST /Startup/RemoteAccess '{"EnableRemoteAccess":true,"EnableAutomaticPortMapping":false}'
  api POST /Startup/Complete
fi
TOKEN=$(api POST /Users/AuthenticateByName "{\"Username\":\"$USER_NAME\",\"Pw\":\"$PASSWORD\"}" | json 'd["AccessToken"]')

# 4. Library with local metadata only, then a scan.
if [[ "$(movies)" != "$COUNT" ]]; then
  if ! api GET /Library/VirtualFolders | json '"\n".join(f["Name"] for f in d)' | grep -qx Movies; then
    log "creating library Movies"
    api POST "/Library/VirtualFolders?name=Movies&collectionType=movies&refreshLibrary=false" '{"LibraryOptions":{"Enabled":true,
      "EnableTrickplayImageExtraction":false,"EnableChapterImageExtraction":false,"EnableRealtimeMonitor":false,"MetadataSavers":[],
      "EnableInternetProviders":false,"TypeOptions":[{"Type":"Movie","MetadataFetchers":[],"ImageFetchers":[]}],
      "PathInfos":[{"Path":"/media/Movies"}]}}'
  fi
  log "scanning"
  api POST /Library/Refresh
  wait_for 900 "$COUNT movies" sh -c "[ \"\$(curl -fsS -H 'Authorization: $AUTH_BASE, Token=\"$TOKEN\"' '$URL/Items?Recursive=true&IncludeItemTypes=Movie&Limit=0' | python3 -c 'import json,sys; print(json.load(sys.stdin)[\"TotalRecordCount\"])')\" = $COUNT ]"
fi
# A server made before the backdrops and logos existed picks them up with a full refresh.
if [[ "$(movies '&ImageTypes=Logo')" != "$COUNT" ]]; then
  log "refreshing images"
  LIBRARY=$(api GET /Library/VirtualFolders | json 'next(f["ItemId"] for f in d if f["Name"] == "Movies")')
  api POST "/Items/$LIBRARY/Refresh?Recursive=true&MetadataRefreshMode=FullRefresh&ImageRefreshMode=FullRefresh&ReplaceAllImages=true"
  for ((i = 0; i < 600; i++)); do [[ "$(movies '&ImageTypes=Logo')" == "$COUNT" ]] && break; sleep 1; done
  [[ "$(movies '&ImageTypes=Logo')" == "$COUNT" ]] || die "timed out waiting for logos"
fi

# The same keys as up.sh writes, so UI tests can start signed in (-ZenAccount) against this server.
read -r SERVER_ID SERVER_NAME < <(api GET /System/Info/Public | json 'd["Id"] + " " + d["ServerName"]')
USER_ID=$(api GET /Users/Me | json 'd["Id"]')
cat >"$DIR/.env" <<EOF
JELLYFIN_URL=$URL
JELLYFIN_USER=$USER_NAME
JELLYFIN_PASSWORD=$PASSWORD
JELLYFIN_USER_ID=$USER_ID
JELLYFIN_TOKEN=$TOKEN
JELLYFIN_SERVER_ID=$SERVER_ID
JELLYFIN_SERVER_NAME=$SERVER_NAME
EOF
log "ready at $URL with $(movies) movies; wrote $DIR/.env"
