#!/usr/bin/env python3
"""Records real responses from the local test server into JellyfinKit's test fixtures.

Run after ./up.sh. Signs in with its own device id, so the token in .env stays valid.
Tokens are redacted from the recorded JSON. Re-run after ./reset.sh, since ids change.
"""
import json
import pathlib
import re
import urllib.parse
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE.parent.parent / "Packages/ZenKit/Tests/JellyfinKitTests/Fixtures"
ENV = dict(line.split("=", 1) for line in (HERE / ".env").read_text().split() if "=" in line)
URL = ENV["JELLYFIN_URL"]
AUTH = 'MediaBrowser Client="Zen Media", Device="fixtures", DeviceId="zen-capture-fixtures", Version="0.1"'
FULL_FIELDS = "Overview,Genres,ProviderIds,DateCreated,Etag,SortName"
IMAGES = "enableImageTypes=Primary,Backdrop,Thumb,Logo&imageTypeLimit=1&enableUserData=true"
PROFILE = {
    "MaxStreamingBitrate": 1_000_000_000, "EnableDirectPlay": True, "EnableDirectStream": False,
    "EnableTranscoding": False, "AutoOpenLiveStream": True,
    "DeviceProfile": {
        "Name": "Zen Media", "MaxStreamingBitrate": 1_000_000_000, "MaxStaticBitrate": 1_000_000_000,
        "DirectPlayProfiles": [{"Type": "Video"}], "TranscodingProfiles": [], "ContainerProfiles": [],
        "CodecProfiles": [],
        "SubtitleProfiles": [{"Format": f, "Method": "External"} for f in ("srt", "subrip", "ass", "ssa", "vtt")]
        + [{"Format": f, "Method": "Embed"} for f in ("subrip", "ass", "ssa", "pgssub", "dvdsub", "dvbsub")],
    },
}
token = None


def call(method, path, body=None):
    auth = AUTH + (f', Token="{token}"' if token else "")
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(URL + path, data=data, method=method, headers={"Authorization": auth})
    if data is not None:
        req.add_header("Content-Type", "application/json")
    with urllib.request.urlopen(req) as r:
        return json.loads(r.read() or "null")


def save(name, value):
    text = json.dumps(value, indent=1, sort_keys=True)
    text = re.sub(r"(ApiKey=)[0-9a-f]+", r"\1REDACTED", text)
    text = re.sub(r'("(?:AccessToken|Secret)": )"[^"]+"', r'\1"REDACTED"', text)
    (OUT / f"{name}.json").write_text(text + "\n")
    print("wrote", name)


def first(path):
    return call("GET", path)["Items"][0]["Id"]


OUT.mkdir(parents=True, exist_ok=True)
save("system_info_public", call("GET", "/System/Info/Public"))
signin = call("POST", "/Users/AuthenticateByName", {"Username": ENV["JELLYFIN_USER"], "Pw": ENV["JELLYFIN_PASSWORD"]})
token = signin["AccessToken"]
save("authenticate_by_name", signin)
save("quick_connect_initiate", call("POST", "/QuickConnect/Initiate"))

views = call("GET", "/UserViews")
save("user_views", views)
libs = {v["CollectionType"]: v["Id"] for v in views["Items"]}
for kind, lib in libs.items():
    save(f"items_{kind}", call("GET", f"/Items?parentId={lib}&recursive=true&includeItemTypes=Movie,Series,Season,Episode"
                                    f"&fields={FULL_FIELDS}&{IMAGES}&sortBy=SortName&startIndex=0&limit=500"))
save("fingerprints_tvshows", call("GET", f"/Items?parentId={libs['tvshows']}&recursive=true"
                                         "&includeItemTypes=Movie,Series,Season,Episode&enableImages=false"
                                         "&enableUserData=true&fields=Etag&enableTotalRecordCount=false&startIndex=0&limit=2000"))
save("next_up", call("GET", f"/Shows/NextUp?limit=20&fields={FULL_FIELDS}&{IMAGES}&enableResumable=false&enableRewatching=false"))

series = first("/Items?recursive=true&includeItemTypes=Series&searchTerm=Test%20Show")
save("seasons", call("GET", f"/Shows/{series}/Seasons?fields={FULL_FIELDS}&{IMAGES}"))
season = call("GET", f"/Shows/{series}/Seasons")["Items"][0]["Id"]
save("episodes", call("GET", f"/Shows/{series}/Episodes?seasonId={season}&fields={FULL_FIELDS}&{IMAGES}"))

for name, slug in (("Test%20Pattern", "test_pattern"), ("HDR%20Demo", "hdr_demo")):
    item = first(f"/Items?recursive=true&includeItemTypes=Movie&searchTerm={name}")
    save(f"item_{slug}", call("GET", f"/Items/{item}"))
    save(f"playback_info_{slug}", call("POST", f"/Items/{item}/PlaybackInfo", PROFILE))
    save(f"media_segments_{slug}", call("GET", f"/MediaSegments/{item}"))

# The details page's extras: people and media sources of a movie, and of a series with its
# first episode, in one request each; More Like This; one person's titles.
DETAILS = "fields=People,MediaSources&enableImageTypes=Primary&imageTypeLimit=1&enableUserData=false"
pattern = first("/Items?recursive=true&includeItemTypes=Movie&searchTerm=Test%20Pattern")
details = call("GET", f"/Items?ids={pattern}&{DETAILS}")
save("details_test_pattern", details)
for name, slug in (("HDR%20Demo", "hdr_demo"), ("Plain%20MP4", "plain_mp4")):
    item = first(f"/Items?recursive=true&includeItemTypes=Movie&searchTerm={name}")
    save(f"details_{slug}", call("GET", f"/Items?ids={item}&{DETAILS}"))
pilot = call("GET", f"/Shows/{series}/Episodes?seasonId={season}")["Items"][0]["Id"]
save("details_test_show", call("GET", f"/Items?ids={series},{pilot}&{DETAILS}"))
save("similar_test_pattern", call("GET", f"/Items/{pattern}/Similar?limit=16&fields={FULL_FIELDS}&{IMAGES}"))
person = details["Items"][0]["People"][0]["Id"]
save("person_titles", call("GET", f"/Items?personIds={person}&recursive=true&includeItemTypes=Movie,Series"
                                  f"&sortBy=ProductionYear,SortName&sortOrder=Descending,Ascending&fields={FULL_FIELDS}&{IMAGES}"))
