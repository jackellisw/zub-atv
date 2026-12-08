#!/usr/bin/env bash
# Generates deterministic test media under scripts/test-server/media/.
# Existing files are kept, so re-running only fills in what is missing.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
MEDIA="$DIR/media"
FFMPEG="${FFMPEG:-$(command -v ffmpeg || echo /opt/homebrew/bin/ffmpeg)}"
TMP="$MEDIA/.tmp"
mkdir -p "$TMP"

ff() { "$FFMPEG" -hide_banner -loglevel error -y "$@"; }

# testsrc2 background with testsrc's elapsed-seconds counter overlaid top left,
# so every frame shows its own timestamp and seeks are visible.
video() { # size rate seconds
  local size=$1 rate=$2 secs=$3
  echo "testsrc2=s=$size:r=$rate:d=$secs[bg];testsrc=s=320x240:r=$rate:d=$secs:n=2,scale=iw*2:ih*2[ts];[bg][ts]overlay=40:40[v]"
}

# Writes to a temp path and renames, so an interrupted run never leaves a partial file behind.
make() { # output, ffmpeg args...
  local out=$1; shift
  if [[ -s "$out" ]]; then echo "exists  ${out#$MEDIA/}"; return; fi
  mkdir -p "$(dirname "$out")"
  local tmp="$TMP/$(basename "$out")"
  ff "$@" "$tmp"
  mv "$tmp" "$out"
  echo "created ${out#$MEDIA/}"
}

# Local NFO metadata and artwork keep titles deterministic; up.sh turns off online fetchers.
text() { # output, content
  [[ -s "$1" ]] && return
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "$2" >"$TMP/text" && mv "$TMP/text" "$1"
  echo "created ${1#$MEDIA/}"
}
art() { # folder seed: poster.jpg (2:3) and backdrop.jpg (16:9) from a testsrc2 frame
  make "$1/poster.jpg" -f lavfi -i "testsrc2=s=1000x1500:d=1,trim=start_frame=$2" -frames:v 1 -q:v 4
  make "$1/backdrop.jpg" -f lavfi -i "testsrc2=s=1920x1080:d=1,hue=h=$2*30" -frames:v 1 -q:v 4
}
movie_nfo() { # folder title year
  text "$1/movie.nfo" "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<movie><title>$2</title><year>$3</year><premiered>$3-01-01</premiered><plot>Zen Media test fixture: $2.</plot></movie>"
}
show_meta() { # show-dir title year seed
  text "$MEDIA/Shows/$1/tvshow.nfo" "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<tvshow><title>$2</title><year>$3</year><premiered>$3-01-01</premiered><plot>Zen Media test fixture: $2.</plot></tvshow>"
  art "$MEDIA/Shows/$1" "$4"
}

COMMON=(-map_metadata -1 -fflags +bitexact -flags:v +bitexact -flags:a +bitexact)
SIX_CH="aevalsrc=0.3*sin(440*2*PI*t)|0.3*sin(554*2*PI*t)|0.3*sin(659*2*PI*t)|0.3*sin(880*2*PI*t)|0.3*sin(330*2*PI*t)|0.3*sin(60*2*PI*t):s=48000:c=5.1"

# Subtitles and chapters for Test Pattern (2020), 3 minutes.
SRT="$TMP/test-pattern.en.srt"
ASS="$TMP/test-pattern.en.ass"
CHAP="$TMP/test-pattern.chapters.txt"
python3 - "$SRT" "$ASS" "$CHAP" <<'PY'
import sys
srt, ass, chap = sys.argv[1:]
def ts(s, sep=","):
    return f"{s//3600:02d}:{s//60%60:02d}:{s%60:02d}{sep}000"
with open(srt, "w") as f:
    for i in range(18):
        f.write(f"{i+1}\n{ts(i*10)} --> {ts(i*10+5)}\nEnglish subtitle line {i+1} at {i*10} seconds\n\n")
with open(ass, "w") as f:
    f.write("""[Script Info]
ScriptType: v4.00+
PlayResX: 1920
PlayResY: 1080

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,Arial,64,&H0000FFFF,&H000000FF,&H00000000,&H80000000,1,0,0,0,100,100,0,0,1,4,2,2,40,40,60,1
Style: Top,Georgia,56,&H00FF80FF,&H000000FF,&H00400000,&H80000000,0,1,0,0,100,100,0,0,1,3,0,8,40,40,60,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
""")
    for i in range(18):
        a, b = i * 10, i * 10 + 5
        st = "Top" if i % 2 else "Default"
        f.write(f"Dialogue: 0,{a//3600}:{a//60%60:02d}:{a%60:02d}.00,{b//3600}:{b//60%60:02d}:{b%60:02d}.00,{st},,0,0,0,,{{\\b1}}Styled ASS{{\\b0}} line {i+1} {{\\i1}}at {a}s{{\\i0}}\n")
with open(chap, "w") as f:
    f.write(";FFMETADATA1\ntitle=Test Pattern\n")
    for i in range(6):
        f.write(f"[CHAPTER]\nTIMEBASE=1/1000\nSTART={i*30000}\nEND={(i+1)*30000}\ntitle=Chapter {i+1}\n")
PY

# (a) Test Pattern (2020): H.264 1080p 23.976 fps, 3 min, en AAC 2.0 + fr AC3 5.1, en SRT + en ASS, chapters every 30 s.
make "$MEDIA/Movies/Test Pattern (2020)/Test Pattern (2020).mkv" \
  -filter_complex "$(video 1920x1080 24000/1001 180)" \
  -f lavfi -t 180 -i "sine=f=440:beep_factor=4:sample_rate=48000,aformat=channel_layouts=stereo" \
  -f lavfi -t 180 -i "$SIX_CH" \
  -i "$SRT" -i "$ASS" -i "$CHAP" \
  -map '[v]' -map 0:a -map 1:a -map 2:s -map 3:s -map_chapters 4 \
  -c:v libx264 -preset veryfast -crf 28 -pix_fmt yuv420p -g 48 \
  -c:a:0 aac -b:a:0 128k -c:a:1 ac3 -b:a:1 384k \
  -c:s:0 srt -c:s:1 ass \
  -metadata:s:a:0 language=eng -metadata:s:a:0 title="English Stereo" \
  -metadata:s:a:1 language=fre -metadata:s:a:1 title="French 5.1" \
  -metadata:s:s:0 language=eng -metadata:s:s:0 title="English SRT" \
  -metadata:s:s:1 language=eng -metadata:s:s:1 title="English Styled ASS" \
  -disposition:a:0 default -disposition:a:1 0 -disposition:s:0 0 -disposition:s:1 0 \
  -metadata title="Test Pattern" "${COMMON[@]}"

# (b) HDR Demo (2021): HEVC Main10 2160p HDR10, 1 min, EAC3 5.1.
# Not "HDR Sample": Jellyfin treats a file named "* sample" as a sample extra and hides it.
# Colour tags go only through x265-params: adding -color_trc/-color_primaries makes
# Jellyfin's ffprobe report the transfer as unknown, so it shows the file as SDR.
make "$MEDIA/Movies/HDR Demo (2021)/HDR Demo (2021).mkv" \
  -filter_complex "$(video 3840x2160 24 60)" \
  -f lavfi -t 60 -i "$SIX_CH" \
  -map '[v]' -map 0:a \
  -c:v libx265 -preset ultrafast -crf 36 -pix_fmt yuv420p10le -profile:v main10 \
  -x265-params "log-level=error:keyint=48:hdr10=1:hdr10-opt=1:repeat-headers=1:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,1):max-cll=1000,400" \
  -c:a eac3 -b:a 384k -metadata:s:a:0 language=eng \
  -metadata title="HDR Demo" "${COMMON[@]}"

# (c) Plain MP4 (2019): H.264 + AAC, 25 fps, 1 min, faststart.
make "$MEDIA/Movies/Plain MP4 (2019)/Plain MP4 (2019).mp4" \
  -filter_complex "$(video 1920x1080 25 60)" \
  -f lavfi -t 60 -i "sine=f=660:beep_factor=4:sample_rate=48000,aformat=channel_layouts=stereo" \
  -map '[v]' -map 0:a \
  -c:v libx264 -preset veryfast -crf 28 -pix_fmt yuv420p -profile:v high -g 50 \
  -c:a aac -b:a 128k -metadata:s:a:0 language=eng -movflags +faststart \
  -metadata title="Plain MP4" "${COMMON[@]}"

episode() { # show-dir file-prefix season episode title
  local show=$1 prefix=$2 s=$3 e=$4 title=$5
  local name; name=$(printf '%s - S%02dE%02d - %s.mkv' "$prefix" "$s" "$e" "$title")
  make "$MEDIA/Shows/$show/Season $(printf %02d "$s")/$name" \
    -filter_complex "$(video 1280x720 24000/1001 120)" \
    -f lavfi -t 120 -i "sine=f=$((300 + s * 100 + e * 20)):beep_factor=4:sample_rate=48000,aformat=channel_layouts=stereo" \
    -map '[v]' -map 0:a \
    -c:v libx264 -preset veryfast -crf 34 -pix_fmt yuv420p -g 48 \
    -c:a aac -b:a 96k -metadata:s:a:0 language=eng \
    -metadata title="$title" "${COMMON[@]}"
  text "$MEDIA/Shows/$show/Season $(printf %02d "$s")/${name%.mkv}.nfo" "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<episodedetails><title>$title</title><season>$s</season><episode>$e</episode><aired>${show: -5:4}-0$s-0$e</aired><plot>$prefix S${s}E${e}: $title.</plot></episodedetails>"
}

# English and French sidecar subtitles, so remembered subtitle choices can be checked across episodes.
sidecars() { # episode path without .mkv, label
  python3 - "$1" "$2" "$TMP" <<'PY'
import os, sys
base, label, tmp = sys.argv[1:]
lines = {"eng": "English subtitle, {label}, {s} s", "fre": "Sous-titre français, {label}, {s} s"}
for lang, text in lines.items():
    out = f"{base}.{lang}.srt"
    if os.path.exists(out):
        continue
    part = os.path.join(tmp, os.path.basename(out))
    with open(part, "w") as f:
        for i, s in enumerate(range(0, 120, 10)):
            f.write(f"{i+1}\n00:{s//60:02d}:{s%60:02d},000 --> 00:{(s+5)//60:02d}:{(s+5)%60:02d},000\n{text.format(label=label, s=s)}\n\n")
    os.replace(part, out)
    print("created", out.split("/media/", 1)[1])
PY
}

episode "Test Show (2022)" "Test Show" 1 1 "Pilot"
episode "Test Show (2022)" "Test Show" 1 2 "Second Light"
episode "Test Show (2022)" "Test Show" 1 3 "Third Signal"
episode "Test Show (2022)" "Test Show" 2 1 "New Season"
episode "Test Show (2022)" "Test Show" 2 2 "Finale"
for e in "1 1 Pilot" "1 2 Second Light" "1 3 Third Signal" "2 1 New Season" "2 2 Finale"; do
  read -r s n title <<<"$e"
  sidecars "$(printf '%s/Shows/Test Show (2022)/Season %02d/Test Show - S%02dE%02d - %s' "$MEDIA" "$s" "$s" "$n" "$title")" "S${s}E${n}"
done
episode "Other Show (2023)" "Other Show" 1 1 "Beginning"
episode "Other Show (2023)" "Other Show" 1 2 "Continuation"

for m in "Test Pattern|2020|1" "HDR Demo|2021|2" "Plain MP4|2019|3"; do
  IFS='|' read -r title year seed <<<"$m"
  movie_nfo "$MEDIA/Movies/$title ($year)" "$title" "$year"
  art "$MEDIA/Movies/$title ($year)" "$seed"
done
show_meta "Test Show (2022)" "Test Show" 2022 4
show_meta "Other Show (2023)" "Other Show" 2023 5

rm -rf "$TMP"
du -sh "$MEDIA"
