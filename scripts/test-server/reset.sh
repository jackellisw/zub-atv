#!/usr/bin/env bash
# Removes the container and deletes its config and cache, so the next ./up.sh runs the wizard again. Media is kept.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
"$DIR/down.sh"
rm -rf "$DIR/config" "$DIR/cache" "$DIR/.env"
echo "deleted config, cache and .env"
