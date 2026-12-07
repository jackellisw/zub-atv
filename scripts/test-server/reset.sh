#!/usr/bin/env bash
# Removes the containers and deletes their config and cache, so the next ./up.sh and ./emby-up.sh
# run the wizard again and ./seerr-up.sh links a fresh Seerr to the new server. Media is kept.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
"$DIR/down.sh"
rm -rf "$DIR/config" "$DIR/cache" "$DIR/seerr-config" "$DIR/.env" "$DIR/emby-config" "$DIR/.env.emby"
echo "deleted config, cache, seerr-config, emby-config, .env and .env.emby"
