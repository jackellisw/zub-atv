# Jellyfin test server

A local Jellyfin in Docker (`zen-jellyfin`, http://localhost:8096) with generated test media, for checking the client end to end.

    ./make-media.sh   # ~1 min, ~270 MB of ffmpeg test media into media/ (skips files that exist)
    ./up.sh           # start container, finish wizard, create libraries, scan, build trickplay, write .env
    ./check.sh        # print version, libraries, counts, Next Up, HDR, trickplay, MediaSegments; non-zero on bad counts
    ./seerr-up.sh     # start Seerr (zen-seerr, http://localhost:5055) linked to this Jellyfin
    ./emby-up.sh      # start Emby (zen-emby, http://localhost:8097) on the same media, write .env.emby
    ./dv-up.sh        # start zen-jellyfin-dv (http://localhost:8099) on media-dv/, state and .env in dv-state/
    ./fake-addon.py   # a Stremio addon at http://127.0.0.1:7010/manifest.json streaming the test media (ui-test.sh starts it and leaves it running)
    ./down.sh         # remove all three containers, keep config and media
    ./reset.sh        # down + delete config/cache/seerr-config/emby-config/.env/.env.emby, so the next up starts from scratch

`up.sh` is idempotent: on a ready server it only signs in and rewrites `.env` (`JELLYFIN_URL`, `JELLYFIN_USER`, `JELLYFIN_PASSWORD`, `JELLYFIN_USER_ID`, `JELLYFIN_TOKEN`, `JELLYFIN_SERVER_ID`, `JELLYFIN_SERVER_NAME`). It keeps the token `.env` already holds while that token works, because signing in again from the same device id ends it for every checkout using it. Login is `zen` / `zenpass`; Quick Connect is on. It also creates users `zen-w1`..`zen-w8` (`ZEN_WORKERS`) with the same password and Next Up seed, one per parallel `scripts/ui-test.sh` worker, and writes each to `.env.wN`; copy `.env*` into a worktree to use them there.

Media: Movies has Test Pattern (H.264 1080p 23.976, eng AAC 2.0 + fre AC3 5.1, eng SRT + styled ASS, chapters every 30 s), HDR Demo (HEVC Main10 2160p HDR10, EAC3 5.1) and Plain MP4 (H.264/AAC 25 fps). Shows has Test Show (S01 x3, S02 x2, each with English and French sidecar SRT subtitles) and Other Show (S01 x2); each S01E01 is marked played to seed Next Up. Every frame shows its elapsed time top left, so seeks are visible.

Titles come from NFO files and online metadata is off, so names never change. The NFOs also give each movie the genre Documentary and each show Drama, plus a small made-up cast (Ada Lumen is in Test Pattern, HDR Demo and Test Show), so the details page's Cast & Crew, person pages and Jellyfin's More Like This have data. Emby 4.10 finds nothing similar among these sparse titles. After editing media, run `./reset.sh && ./up.sh`; `make-media.sh` rewrites an NFO whose content changed.

`derive-format-fixtures.py` writes the Dolby Atmos and DTS-HD MA format fixtures, which ffmpeg cannot encode, from real recordings with the audio streams swapped.

Seerr (`ghcr.io/seerr-team/seerr:v3.5.2`) is set up through its own API: the first Jellyfin sign-in links the server and makes `zen` Seerr's admin, both libraries are enabled, and setup is marked done. It reaches Jellyfin at `host.docker.internal:8096` and needs internet for TMDB. `capture-seerr-fixtures.py` records SeerrKit's test fixtures from it, and SeerrKit's live tests run whenever it is up.

`fake-addon.py` is a Stremio addon for the app's Discover UI tests. It answers for two real titles Seerr's TMDB data resolves, Big Buck Bunny (`tt1254207`, three streams: 1080p, 4K HDR, 720p MP4) and Breaking Bad (`tt0903747`, one stream for any episode), with links to the test media it serves itself through `serve-media.py`'s byte-range handler; every other id gets no streams. `DiscoverUITests` skip without Seerr. One of them gives Plain MP4 the TMDB id of the day's first Popular Movie for its length, and removes it again.

Emby (`emby/embyserver:latest`, 4.10.3 when written) is set up through its own startup API the same way: user `zen` / `zenpass`, Movies and Shows from the NFO files with online fetchers off, each S01E01 played. It mounts `media/` read-only from the main checkout, so every worktree shares one copy. Its libraries keep resume points from the first second (`MinResumeDurationSeconds: 0`), since every test file is short. `emby-up.sh` writes `.env.emby` (`EMBY_URL`, `EMBY_USER`, `EMBY_PASSWORD`, `EMBY_USER_ID`, `EMBY_TOKEN`); EmbyKit's live tests run whenever it exists, and `capture-emby-fixtures.py` records EmbyKit's test fixtures from the server.

Dolby Vision is opt-in: `ZEN_DOLBY_VISION=1 ./make-media.sh` also writes Dolby Vision Demo (2022, profile 8.1 over an HDR10 base layer) and Dolby Vision P5 Demo (2023, profile 5) to `media-dv/`: HEVC Main10 2160p 24 fps, 30 s, EAC3 5.1, English SRT. It needs `brew install x265 dovi_tool mkvtoolnix`; x265 embeds a `dovi_tool generate` RPU and mkvmerge writes the DV configuration record, which ffmpeg drops when muxing raw HEVC. Only `zen-jellyfin-dv` mounts `media-dv/`, so `zen-jellyfin` and `zen-emby` keep their counts. `dv-up.sh` runs `up.sh` with `ZEN_*` overrides (name, port, state dir, media dir, expected counts); `down.sh` and `reset.sh` leave it alone, so remove it with `docker rm -f zen-jellyfin-dv && rm -rf dv-state`.
