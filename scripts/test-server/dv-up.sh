#!/usr/bin/env bash
# Starts zen-jellyfin-dv (http://localhost:8099) on media-dv/ from `ZEN_DOLBY_VISION=1 ./make-media.sh`,
# with its config, cache and .env in dv-state/. zen-jellyfin and its media stay untouched.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
[[ -d "$DIR/media-dv/Movies" ]] || { echo "[dv-up] error: no media-dv; run ZEN_DOLBY_VISION=1 ./make-media.sh first" >&2; exit 1; }
ZEN_NAME=zen-jellyfin-dv ZEN_PORT=8099 ZEN_STATE_DIR="$DIR/dv-state" ZEN_MEDIA="$DIR/media-dv" \
  ZEN_EXPECT_MOVIES=2 ZEN_EXPECT_SERIES=0 ZEN_EXPECT_EPISODES=0 ZEN_WORKERS=0 exec "$DIR/up.sh"
