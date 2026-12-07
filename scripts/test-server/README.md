# Jellyfin test server

A local Jellyfin in Docker (`zen-jellyfin`, http://localhost:8096) with generated test media, for checking the client end to end.

    ./make-media.sh   # ~1 min, ~270 MB of ffmpeg test media into media/ (skips files that exist)
    ./up.sh           # start container, finish wizard, create libraries, scan, build trickplay, write .env
    ./check.sh        # print version, libraries, counts, Next Up, HDR, trickplay, MediaSegments; non-zero on bad counts
    ./seerr-up.sh     # start Seerr (zen-seerr, http://localhost:5055) linked to this Jellyfin
    ./down.sh         # remove both containers, keep config and media
    ./reset.sh        # down + delete config/cache/seerr-config/.env, so the next up.sh starts from scratch

`up.sh` is idempotent: on a ready server it only signs in and rewrites `.env` (`JELLYFIN_URL`, `JELLYFIN_USER`, `JELLYFIN_PASSWORD`, `JELLYFIN_USER_ID`, `JELLYFIN_TOKEN`). Login is `zen` / `zenpass`; Quick Connect is on.

Media: Movies has Test Pattern (H.264 1080p 23.976, eng AAC 2.0 + fre AC3 5.1, eng SRT + styled ASS, chapters every 30 s), HDR Demo (HEVC Main10 2160p HDR10, EAC3 5.1) and Plain MP4 (H.264/AAC 25 fps). Shows has Test Show (S01 x3, S02 x2) and Other Show (S01 x2); each S01E01 is marked played to seed Next Up. Every frame shows its elapsed time top left, so seeks are visible.

Titles come from NFO files and online metadata is off, so names never change. After editing media, run `./reset.sh && ./up.sh`.

Seerr (`ghcr.io/seerr-team/seerr:v3.5.2`) is set up through its own API: the first Jellyfin sign-in links the server and makes `zen` Seerr's admin, both libraries are enabled, and setup is marked done. It reaches Jellyfin at `host.docker.internal:8096` and needs internet for TMDB. `capture-seerr-fixtures.py` records SeerrKit's test fixtures from it, and SeerrKit's live tests run whenever it is up.
