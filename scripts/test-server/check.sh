#!/usr/bin/env bash
# Prints the test server's state using the token in .env. Exits non-zero if item counts are wrong.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
[[ -f "$DIR/.env" ]] || { echo "no .env; run ./up.sh first" >&2; exit 1; }
# shellcheck source=/dev/null
source "$DIR/.env"
EXPECT_MOVIES=3 EXPECT_SERIES=3 EXPECT_EPISODES=24

api() {
  curl -fsS -H "Authorization: MediaBrowser Client=\"zen-test-server\", Device=\"script\", DeviceId=\"zen-test-server\", Version=\"1.0\", Token=\"$JELLYFIN_TOKEN\"" "$JELLYFIN_URL$1"
}
json() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }
count() { api "/Items?Recursive=true&IncludeItemTypes=$1&Limit=0" | json 'd["TotalRecordCount"]'; }

MOVIES=$(count Movie) SERIES=$(count Series) EPISODES=$(count Episode)
MOVIE=$(api "/Items?Recursive=true&IncludeItemTypes=Movie&SearchTerm=Test%20Pattern&Fields=Trickplay&Limit=1" | json 'json.dumps(d["Items"][0])')
MOVIE_ID=$(json 'd["Id"]' <<<"$MOVIE")
MOVIE_NAME=$(json 'd["Name"]' <<<"$MOVIE")
TRICKPLAY=$(json '"yes, widths " + ",".join(sorted({w for v in d["Trickplay"].values() for w in v})) if d.get("Trickplay") else "no"' <<<"$MOVIE")
if SEGMENTS=$(api "/MediaSegments/$MOVIE_ID"); then
  SEGMENTS="yes, $(json 'd["TotalRecordCount"]' <<<"$SEGMENTS") segments"
else
  SEGMENTS=no
fi

echo "server:        $JELLYFIN_URL"
echo "version:       $(api /System/Info | json 'd["Version"]')"
echo "libraries:     $(api /Library/VirtualFolders | json '", ".join(f"{f["Name"]} ({f["CollectionType"]})" for f in d)')"
echo "movies:        $MOVIES (expected $EXPECT_MOVIES)"
echo "series:        $SERIES (expected $EXPECT_SERIES)"
echo "episodes:      $EPISODES (expected $EXPECT_EPISODES)"
echo "next up:       $(api "/Shows/NextUp?userId=$JELLYFIN_USER_ID" | json '", ".join(f"{i["SeriesName"]} S{i["ParentIndexNumber"]:02d}E{i["IndexNumber"]:02d}" for i in d["Items"]) or "none"')"
echo "hdr:           $(api "/Items?Recursive=true&IncludeItemTypes=Movie&SearchTerm=HDR%20Demo&Fields=MediaStreams" | json '" / ".join(f"{i["Name"]}: {v["Codec"]} {v["Width"]}x{v["Height"]} {v.get("VideoRangeType")}" for i in d["Items"] for v in i["MediaStreams"] if v["Type"] == "Video")')"
echo "trickplay:     $TRICKPLAY ($MOVIE_NAME)"
echo "mediasegments: $SEGMENTS ($MOVIE_NAME)"

[[ "$MOVIES" == "$EXPECT_MOVIES" && "$SERIES" == "$EXPECT_SERIES" && "$EPISODES" == "$EXPECT_EPISODES" ]] || {
  echo "FAIL: item counts do not match" >&2
  exit 1
}
echo "OK"
