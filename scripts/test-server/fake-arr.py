#!/usr/bin/env python3
"""A local Radarr and Sonarr for the Seerr request sheet's end-to-end checks.

Serves the slice of the v3 API that Seerr calls to list quality profiles and root folders,
Radarr under http://127.0.0.1:7020/radarr/api/v3 and Sonarr under /sonarr/api/v3. seerr-up.sh
registers both with Seerr. Looking up and adding a title answer as the real service would
and keep nothing, and every library list is empty, so Seerr's scans find nothing.

Usage: scripts/test-server/fake-arr.py [port]
"""
import http.server
import json
import sys
import urllib.parse

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 7020
TB = 1_000_000_000_000

SERVICES = {
    "radarr": {
        "version": "5.14.0.9383",
        "qualityprofile": [{"id": 1, "name": "Any"}, {"id": 4, "name": "HD-1080p"}, {"id": 5, "name": "Ultra-HD"},
                           {"id": 6, "name": "HD - 720p/1080p"}],
        "rootfolder": [{"id": 1, "path": "/data/movies", "freeSpace": 3 * TB, "totalSpace": 8 * TB},
                       {"id": 2, "path": "/data/kids-movies", "freeSpace": 900_000_000_000, "totalSpace": 2 * TB}],
    },
    "sonarr": {
        "version": "4.0.11.2680",
        "qualityprofile": [{"id": 1, "name": "Any"}, {"id": 4, "name": "HD-1080p"}, {"id": 6, "name": "HD - 720p/1080p"}],
        "rootfolder": [{"id": 1, "path": "/data/tv", "freeSpace": 3 * TB, "totalSpace": 8 * TB},
                       {"id": 2, "path": "/data/anime", "freeSpace": 1 * TB, "totalSpace": 2 * TB}],
    },
}


class Handler(http.server.BaseHTTPRequestHandler):
    def route(self):
        # The real services match paths in any case; Seerr asks for qualityProfile and rootFolder.
        parts = urllib.parse.urlsplit(self.path).path.strip("/").lower().split("/")
        if len(parts) < 4 or parts[0] not in SERVICES or parts[1:3] != ["api", "v3"]:
            return None, None
        return SERVICES[parts[0]], "/".join(parts[3:])

    def do_GET(self):
        service, resource = self.route()
        if service is None:
            return self.send_error(404)
        if resource == "system/status":
            return self.json({"version": service["version"], "urlBase": ""})
        if resource in ("qualityprofile", "rootfolder"):
            return self.json(service[resource])
        if resource == "queue":
            return self.json({"page": 1, "pageSize": 0, "totalRecords": 0, "records": []})
        if resource in ("movie/lookup", "series/lookup"):
            # Seerr looks a title up before adding it: tmdb:ID for a movie, tvdb:ID for a show.
            term = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query).get("term", [""])[0]
            source, _, id = term.partition(":")
            return self.json([{f"{source}Id": int(id or 0), "title": "", "hasFile": False, "monitored": False,
                               "tags": [], "seasons": []}])
        if resource in ("tag", "movie", "series", "episode"):
            return self.json([])
        return self.send_error(404)

    def do_POST(self):
        service, resource = self.route()
        length = int(self.headers.get("Content-Length") or 0)
        body = json.loads(self.rfile.read(length) or b"{}")
        if service is None:
            return self.send_error(404)
        if resource in ("movie", "series", "tag", "command"):
            return self.json({**body, "id": 1}, status=201)
        return self.send_error(404)

    def json(self, value, status=200):
        body = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, format, *args):
        print(f"[fake-arr] {self.command} {self.path}", file=sys.stderr, flush=True)


if __name__ == "__main__":
    print(f"[fake-arr] Radarr at http://127.0.0.1:{PORT}/radarr, Sonarr at /sonarr", file=sys.stderr, flush=True)
    http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
