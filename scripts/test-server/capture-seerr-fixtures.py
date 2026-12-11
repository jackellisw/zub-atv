#!/usr/bin/env python3
"""Records real responses from the local Seerr into SeerrKit's test fixtures.

Run after ./up.sh and ./seerr-up.sh. Clears earlier requests for the two titles it
requests, so every run records the same shapes. TMDB data drifts, so the tests assert
shapes and stable facts (ids, titles), not counts.
"""
import http.cookiejar
import json
import pathlib
import urllib.error
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE.parent.parent / "Packages/ZenKit/Tests/SeerrKitTests/Fixtures"
URL = "http://localhost:5055/api/v1"
MOVIE, SHOW = 10378, 1396  # Big Buck Bunny, Breaking Bad
opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))


def call(method, path, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(URL + path, data=data, method=method)
    if data is not None:
        req.add_header("Content-Type", "application/json")
    with opener.open(req) as r:
        raw = r.read()
        return json.loads(raw) if raw else None


def save(name, value):
    (OUT / f"{name}.json").write_text(json.dumps(value, indent=1, ensure_ascii=False) + "\n")
    print("wrote", name)


def clear(kind, tmdb_id):
    media = call("GET", f"/{kind}/{tmdb_id}").get("mediaInfo")
    if media:
        call("DELETE", f"/media/{media['id']}")


OUT.mkdir(parents=True, exist_ok=True)
save("auth_jellyfin", call("POST", "/auth/jellyfin", {"username": "zen", "password": "zenpass"}))
save("auth_me", call("GET", "/auth/me"))
save("discover_trending", call("GET", "/discover/trending?page=1"))
save("discover_tv", call("GET", "/discover/tv?page=1"))
save("search_big_buck_bunny", call("GET", "/search?query=Big%20Buck%20Bunny&page=1"))
save("quickconnect_initiate", call("POST", "/auth/jellyfin/quickconnect/initiate"))
save("tv_season", call("GET", f"/tv/{SHOW}/season/1"))
save("movie_fight_club", call("GET", "/movie/550"))  # a movie with a director, writers and cast
save("ratings_movie", call("GET", f"/movie/{MOVIE}/ratingscombined"))
save("ratings_tv", call("GET", f"/tv/{SHOW}/ratings"))
# The fake Radarr and Sonarr seerr-up.sh registers, which fake-arr.py serves.
for service in ("radarr", "sonarr"):
    save(f"service_{service}", call("GET", f"/service/{service}"))
    save(f"service_{service}_0", call("GET", f"/service/{service}/0"))

clear("movie", MOVIE)
clear("tv", SHOW)
save("movie_unrequested", call("GET", f"/movie/{MOVIE}"))
save("tv_unrequested", call("GET", f"/tv/{SHOW}"))
save("request_movie", call("POST", "/request", {"mediaType": "movie", "mediaId": MOVIE}))
save("request_tv", call("POST", "/request", {"mediaType": "tv", "mediaId": SHOW, "seasons": [1]}))
save("movie_requested", call("GET", f"/movie/{MOVIE}"))
save("tv_requested", call("GET", f"/tv/{SHOW}"))
clear("movie", MOVIE)
clear("tv", SHOW)
