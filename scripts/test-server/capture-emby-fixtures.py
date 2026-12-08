#!/usr/bin/env python3
"""Records real responses from the local Emby test server into EmbyKit's test fixtures.

Run after ./emby-up.sh. Signs in with its own device id, so the token in .env.emby stays valid.
Tokens are redacted from the recorded JSON. Re-run after ./reset.sh, since ids change.
The queries match what MediaBrowserKit's ServerCore sends with the Emby dialect.
"""
import json
import pathlib
import re
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE.parent.parent / "Packages/ZenKit/Tests/EmbyKitTests/Fixtures"
ENV = dict(line.split("=", 1) for line in (HERE / ".env.emby").read_text().split() if "=" in line)
URL = ENV["EMBY_URL"]
AUTH = 'MediaBrowser Client="Zen Media", Device="fixtures", DeviceId="zen-capture-emby-fixtures", Version="0.1"'
FULL_FIELDS = "Overview,Genres,ProviderIds,DateCreated,Etag,SortName,ProductionYear,PremiereDate,OfficialRating,CommunityRating,CriticRating"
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
    text = re.sub(r"(api_key=)[0-9a-f]+", r"\1REDACTED", text)
    text = re.sub(r'("AccessToken": )"[^"]+"', r'\1"REDACTED"', text)
    (OUT / f"{name}.json").write_text(text + "\n")
    print("wrote", name)


OUT.mkdir(parents=True, exist_ok=True)
save("system_info_public", call("GET", "/System/Info/Public"))
signin = call("POST", "/Users/AuthenticateByName", {"Username": ENV["EMBY_USER"], "Pw": ENV["EMBY_PASSWORD"]})
token = signin["AccessToken"]
user = signin["User"]["Id"]
save("authenticate_by_name", {k: signin[k] for k in ("AccessToken", "ServerId", "User")})

views = call("GET", f"/Users/{user}/Views")
save("user_views", views)
libs = {v["CollectionType"]: v["Id"] for v in views["Items"] if v.get("CollectionType")}
for kind, lib in libs.items():
    save(f"items_{kind}", call("GET", f"/Items?parentId={lib}&recursive=true&includeItemTypes=Movie,Series,Season,Episode"
                                    f"&fields={FULL_FIELDS}&{IMAGES}&sortBy=SortName&startIndex=0&limit=500&userId={user}"))
save("fingerprints_tvshows", call("GET", f"/Items?parentId={libs['tvshows']}&recursive=true"
                                         "&includeItemTypes=Movie,Series,Season,Episode&enableImages=false"
                                         f"&enableUserData=true&fields=Etag&enableTotalRecordCount=false&startIndex=0&limit=2000&userId={user}"))
save("next_up", call("GET", f"/Shows/NextUp?limit=20&fields={FULL_FIELDS}&{IMAGES}&LegacyNextUp=true&userId={user}"))

series = call("GET", f"/Items?recursive=true&includeItemTypes=Series&searchTerm=Test%20Show&userId={user}")["Items"][0]["Id"]
save("seasons", call("GET", f"/Shows/{series}/Seasons?fields={FULL_FIELDS}&{IMAGES}&userId={user}"))
season = call("GET", f"/Shows/{series}/Seasons?userId={user}")["Items"][0]["Id"]
save("episodes", call("GET", f"/Shows/{series}/Episodes?seasonId={season}&fields={FULL_FIELDS}&{IMAGES}&userId={user}"))

for name, slug in (("Test%20Pattern", "test_pattern"), ("HDR%20Demo", "hdr_demo")):
    item = call("GET", f"/Items?recursive=true&includeItemTypes=Movie&searchTerm={name}")["Items"][0]["Id"]
    save(f"item_{slug}", call("GET", f"/Users/{user}/Items/{item}"))
    save(f"playback_info_{slug}", call("POST", f"/Items/{item}/PlaybackInfo?userId={user}", PROFILE))

# The details page's extras, as capture-fixtures.py records them from Jellyfin.
DETAILS = f"fields=People,MediaSources&enableImageTypes=Primary&imageTypeLimit=1&enableUserData=false&userId={user}"
pattern = call("GET", "/Items?recursive=true&includeItemTypes=Movie&searchTerm=Test%20Pattern")["Items"][0]["Id"]
details = call("GET", f"/Items?ids={pattern}&{DETAILS}")
save("details_test_pattern", details)
person = details["Items"][0]["People"][0]["Id"]
save("person_titles", call("GET", f"/Items?personIds={person}&recursive=true&includeItemTypes=Movie,Series"
                                  f"&sortBy=ProductionYear,SortName&sortOrder=Descending,Ascending&fields={FULL_FIELDS}&{IMAGES}&userId={user}"))
