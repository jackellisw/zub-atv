#!/usr/bin/env bash
# Stops and removes the zen-jellyfin, zen-seerr and zen-emby containers. Config, cache and media are kept.
set -euo pipefail
for name in zen-jellyfin zen-seerr zen-emby; do
  if docker container inspect "$name" >/dev/null 2>&1; then
    docker rm -f "$name" >/dev/null
    echo "removed container $name"
  else
    echo "container $name not present"
  fi
done
