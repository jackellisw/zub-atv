#!/usr/bin/env python3
"""A local Stremio addon for end-to-end checks of addon playback.

Serves a manifest at http://127.0.0.1:7010/manifest.json and streams for two real titles
that Seerr's TMDB data resolves, each pointing at the local test media, which it serves
itself through scripts/serve-media.py's byte-range handler under /media/:

  movie  tt1254207  Big Buck Bunny: three streams (1080p, 4K HDR, 720p MP4)
  series tt0903747  Breaking Bad: one stream for any episode, cycling through Test Show's
                    season 1 files, all in one binge group

Every other id gets an empty list, as a real addon does for a title it lacks.
Usage: scripts/test-server/fake-addon.py [port]. The media folder is the main checkout's
scripts/test-server/media (shared by every worktree), or $ZEN_MEDIA.
"""
import functools
import http.server
import importlib.util
import json
import os
import pathlib
import subprocess
import sys
import urllib.parse

HERE = pathlib.Path(__file__).resolve().parent
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 7010
BASE = f"http://127.0.0.1:{PORT}"


def media_dir():
    if os.environ.get("ZEN_MEDIA"):
        return pathlib.Path(os.environ["ZEN_MEDIA"])
    worktrees = subprocess.check_output(["git", "-C", str(HERE), "worktree", "list", "--porcelain"], text=True)
    main = worktrees.splitlines()[0].removeprefix("worktree ")
    return pathlib.Path(main) / "scripts/test-server/media"


MEDIA = media_dir()
sys.dont_write_bytecode = True  # no __pycache__ beside serve-media.py
spec = importlib.util.spec_from_file_location("serve_media", HERE.parent / "serve-media.py")
serve_media = importlib.util.module_from_spec(spec)
spec.loader.exec_module(serve_media)

MANIFEST = {
    "id": "local.zen.fake-addon",
    "version": "1.0.0",
    "name": "Zen Test Addon",
    "description": "Streams of the local test media for two real titles.",
    "types": ["movie", "series"],
    "idPrefixes": ["tt"],
    "resources": ["stream"],
    "catalogs": [],
}


def media_url(relative):
    return f"{BASE}/media/" + urllib.parse.quote(relative)


def stream(name, description, relative, filename, binge=None):
    hints = {"filename": filename, "videoSize": (MEDIA / relative).stat().st_size}
    if binge:
        hints["bingeGroup"] = binge
    return {"name": name, "description": description, "url": media_url(relative), "behaviorHints": hints}


def movie_streams(imdb):
    if imdb != "tt1254207":
        return []
    return [
        stream("Zen Test\n1080p", "Big Buck Bunny 1080p\nH.264 AAC", "Movies/Test Pattern (2020)/Test Pattern (2020).mkv",
               "Big.Buck.Bunny.2008.1080p.BluRay.x264.mkv"),
        stream("Zen Test\n4K HDR", "Big Buck Bunny 2160p HDR10\nHEVC EAC3", "Movies/HDR Demo (2021)/HDR Demo (2021).mkv",
               "Big.Buck.Bunny.2008.2160p.UHD.HDR10.HEVC.mkv"),
        stream("Zen Test\n720p", "Big Buck Bunny 720p\nMP4", "Movies/Plain MP4 (2019)/Plain MP4 (2019).mp4",
               "Big.Buck.Bunny.2008.720p.WEB.mp4"),
    ]


def episode_streams(stremio_id):
    parts = stremio_id.split(":")
    if len(parts) != 3 or parts[0] != "tt0903747":
        return []
    season, episode = int(parts[1]), int(parts[2])
    files = sorted((MEDIA / "Shows/Test Show (2022)/Season 01").glob("*.mkv"))
    file = files[(episode - 1) % len(files)].relative_to(MEDIA).as_posix()
    return [stream("Zen Test\n1080p", f"Breaking Bad S{season:02d}E{episode:02d} 1080p\nH.264", file,
                   f"Breaking.Bad.S{season:02d}E{episode:02d}.1080p.x264.mkv", binge="zen-test-1080p")]


class Handler(serve_media.RangeHandler):
    def do_GET(self):
        path = urllib.parse.unquote(urllib.parse.urlsplit(self.path).path)
        if path == "/manifest.json":
            return self.json(MANIFEST)
        if path.startswith("/stream/") and path.endswith(".json"):
            _, _, kind, content = path[: -len(".json")].split("/", 3)
            streams = movie_streams(content) if kind == "movie" else episode_streams(content) if kind == "series" else []
            return self.json({"streams": streams})
        if path.startswith("/media/"):
            self.path = self.path[len("/media"):]
            return super().do_GET()
        self.send_error(404)

    def do_HEAD(self):
        if self.path.startswith("/media/"):
            self.path = self.path[len("/media"):]
        return super().do_HEAD()

    def json(self, value):
        body = json.dumps(value).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    if not (MEDIA / "Movies").is_dir():
        sys.exit(f"[fake-addon] no media at {MEDIA}; run make-media.sh in the main checkout first")
    print(f"[fake-addon] {BASE}/manifest.json serving {MEDIA}", file=sys.stderr, flush=True)
    serve_media.Server(("127.0.0.1", PORT), functools.partial(Handler, directory=str(MEDIA))).serve_forever()
