#!/usr/bin/env python3
"""Writes the format fixtures that ffmpeg test media cannot produce.

ffmpeg encodes neither Dolby Atmos nor DTS-HD MA, so these start from real recordings
(details_hdr_demo.json and playback_info_dolby_vision.json, from capture-fixtures.py and the
Dolby Vision server) and swap in audio streams with the fields Jellyfin 10.10+ reports for
such tracks: ffprobe's profile, `AudioSpatialFormat` and the display title built from them.
"""
import copy
import json
import pathlib

FIXTURES = pathlib.Path(__file__).resolve().parent.parent.parent / "Packages/ZenKit/Tests/JellyfinKitTests/Fixtures"


def load(name):
    return json.loads((FIXTURES / f"{name}.json").read_text())


def audio(index, codec, profile, spatial, layout, channels, display, title=None, default=False):
    stream = {
        "AudioSpatialFormat": spatial, "BitRate": 4_500_000 if channels == 8 else 640_000, "ChannelLayout": layout,
        "Channels": channels, "Codec": codec, "DisplayTitle": display, "Index": index, "IsDefault": default,
        "IsExternal": False, "IsForced": False, "IsHearingImpaired": False, "IsOriginal": False, "Language": "eng",
        "LocalizedLanguage": "English", "Profile": profile, "SampleRate": 48000, "Type": "Audio",
        "VideoRange": "Unknown", "VideoRangeType": "Unknown",
    }
    if title:
        stream["Title"] = title
    return stream


def derive(name, title, video, audios, versions=1):
    result = copy.deepcopy(load("details_hdr_demo"))
    item = result["Items"][0]
    item["Name"] = title
    source = item["MediaSources"][0]
    source["Name"] = title
    source["MediaStreams"] = [video] + audios
    item["MediaSources"] = [source] + [dict(copy.deepcopy(source), Id=f"{source['Id']}-{n}") for n in range(1, versions)]
    (FIXTURES / f"{name}.json").write_text(json.dumps(result, indent=1, sort_keys=True) + "\n")
    print("wrote", name)


dv_video = next(s for s in load("playback_info_dolby_vision")["MediaSources"][0]["MediaStreams"] if s["Type"] == "Video")
hdr_video = next(s for s in load("details_hdr_demo")["Items"][0]["MediaSources"][0]["MediaStreams"] if s["Type"] == "Video")

derive("details_dv_truehd_atmos", "Dolby Vision Atmos", dv_video, [
    audio(1, "truehd", "Dolby TrueHD + Dolby Atmos", "DolbyAtmos", "7.1", 8,
          "TrueHD Atmos 7.1 - English - Dolby TrueHD + Dolby Atmos - 7.1 - Default", "TrueHD Atmos 7.1", default=True),
    audio(2, "ac3", None, "None", "5.1", 6, "Compatibility - English - Dolby Digital - 5.1", "Compatibility"),
])
derive("details_hdr10_dts_hd_ma", "HDR10 DTS-HD MA", hdr_video, [
    audio(1, "dts", "DTS", "None", "5.1", 6, "English - DTS - 5.1"),
    audio(2, "dts", "DTS-HD MA", "None", "7.1", 8, "English - DTS-HD MA - 7.1 - Default", default=True),
], versions=2)
