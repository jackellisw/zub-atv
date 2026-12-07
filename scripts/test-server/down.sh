#!/usr/bin/env bash
# Stops and removes the zen-jellyfin container. Config, cache and media are kept.
set -euo pipefail
if docker container inspect zen-jellyfin >/dev/null 2>&1; then
  docker rm -f zen-jellyfin >/dev/null
  echo "removed container zen-jellyfin"
else
  echo "container zen-jellyfin not present"
fi
