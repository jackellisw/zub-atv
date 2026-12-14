#!/usr/bin/env bash
# Generates deterministic test media under scripts/test-server/media/.
# Existing files are kept, so re-running only fills in what is missing.
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
MEDIA="$DIR/media"
FFMPEG="${FFMPEG:-$(command -v ffmpeg || echo /opt/homebrew/bin/ffmpeg)}"
TMP="$MEDIA/.tmp"
if [[ "${ZEN_DOLBY_VISION:-}" == 1 ]]; then
  for tool in x265 dovi_tool mkvmerge ffprobe; do
    command -v "$tool" >/dev/null || { echo "error: ZEN_DOLBY_VISION=1 needs $tool; brew install x265 dovi_tool mkvtoolnix ffmpeg" >&2; exit 1; }
  done
fi
mkdir -p "$TMP"

ff() { "$FFMPEG" -hide_banner -loglevel error -y "$@"; }

# testsrc2 background with testsrc's elapsed-seconds counter overlaid top left,
# so every frame shows its own timestamp and seeks are visible.
video() { # size rate seconds
  local size=$1 rate=$2 secs=$3
  echo "testsrc2=s=$size:r=$rate:d=${secs}[bg];testsrc=s=320x240:r=$rate:d=$secs:n=2,scale=iw*2:ih*2[ts];[bg][ts]overlay=40:40[v]"
}

# Writes to a temp path and renames, so an interrupted run never leaves a partial file behind.
make() { # output, ffmpeg args...
  local out=$1; shift
  if [[ -s "$out" ]]; then echo "exists  ${out#"$MEDIA"/}"; return; fi
  mkdir -p "$(dirname "$out")"
  local tmp
  tmp="$TMP/$(basename "$out")"
  ff "$@" "$tmp"
  mv "$tmp" "$out"
  echo "created ${out#"$MEDIA"/}"
}

# Local NFO metadata and artwork keep titles deterministic; up.sh turns off online fetchers.
# Rewritten when the content changes, so NFO edits reach media made earlier.
text() { # output, content
  mkdir -p "$(dirname "$1")"
  printf '%s\n' "$2" >"$TMP/text"
  if cmp -s "$TMP/text" "$1"; then rm "$TMP/text"; return; fi
  mv "$TMP/text" "$1"
  echo "wrote   ${1#"$MEDIA"/}"
}
art() { # folder seed: poster.jpg (2:3) and backdrop.jpg (16:9) from a testsrc2 frame
  make "$1/poster.jpg" -f lavfi -i "testsrc2=s=1000x1500:d=1,trim=start_frame=$2" -frames:v 1 -q:v 4
  make "$1/backdrop.jpg" -f lavfi -i "testsrc2=s=1920x1080:d=1,hue=h=$2*30" -frames:v 1 -q:v 4
}
# Cast and crew as NFO elements. A shared genre and shared people give the servers'
# Similar something to match on.
people() { # "actor:Name|Role" "director:Name" "writer:Name"...
  local entry kind rest order=0
  for entry in "$@"; do
    kind=${entry%%:*} rest=${entry#*:}
    case $kind in
      actor) printf '<actor><name>%s</name><role>%s</role><order>%d</order><type>Actor</type></actor>' "${rest%%|*}" "${rest#*|}" $((order++)) ;;
      director) printf '<director>%s</director>' "$rest" ;;
      writer) printf '<credits>%s</credits>' "$rest" ;;
      trailer) printf '<trailer>%s</trailer>' "${rest//&/&amp;}" ;;
    esac
  done
}
movie_nfo() { # folder title year genre people...
  local dir=$1 title=$2 year=$3 genre=$4; shift 4
  text "$dir/movie.nfo" "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<movie><title>$title</title><year>$year</year><premiered>$year-01-01</premiered><plot>Zen Media test fixture: $title.</plot><genre>$genre</genre>$(people "$@")</movie>"
}
show_meta() { # show-dir title year seed genre people...
  local dir=$1 title=$2 year=$3 seed=$4 genre=$5; shift 5
  text "$MEDIA/Shows/$dir/tvshow.nfo" "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<tvshow><title>$title</title><year>$year</year><premiered>$year-01-01</premiered><plot>Zen Media test fixture: $title.</plot><genre>$genre</genre>$(people "$@")</tvshow>"
  art "$MEDIA/Shows/$dir" "$seed"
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

# Long Saga (2024): Specials and 16 seasons of one short episode each, some with long names
# from season.nfo, for the details page's season picker.
long_saga() { # season title
  local s=$1 title=$2 dir; dir="$MEDIA/Shows/Long Saga (2024)/Season $(printf %02d "$1")"
  local name; name=$(printf 'Long Saga - S%02dE01 - Chapter %d' "$s" "$s")
  make "$dir/$name.mkv" \
    -filter_complex "$(video 640x360 24 20)" \
    -f lavfi -t 20 -i "sine=f=$((300 + s * 40)):beep_factor=4:sample_rate=48000,aformat=channel_layouts=stereo" \
    -map '[v]' -map 0:a -c:v libx264 -preset veryfast -crf 34 -pix_fmt yuv420p -g 48 \
    -c:a aac -b:a 64k -metadata:s:a:0 language=eng -metadata title="Chapter $s" "${COMMON[@]}"
  text "$dir/$name.nfo" "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<episodedetails><title>Chapter $s</title><season>$s</season><episode>1</episode><aired>2024-01-$(printf %02d $((s + 1)))</aired><plot>Long Saga S${s}E1.</plot></episodedetails>"
  text "$dir/season.nfo" "<?xml version=\"1.0\" encoding=\"UTF-8\"?>
<season><title>$title</title><seasonnumber>$s</seasonnumber></season>"
}
long_saga 0 "Specials: Behind the Scenes, Deleted Scenes and Other Extras"
for s in $(seq 1 16); do
  case $s in
    2) long_saga 2 "Season 2: The Long Name of the Arc" ;;
    9) long_saga 9 "Series 9" ;;
    12) long_saga 12 "Season 12: An Exceptionally Long Season Title That Keeps Going and Going" ;;
    *) long_saga "$s" "Season $s" ;;
  esac
done

# Test Pattern's local trailer: both servers file "<movie>-trailer.<ext>" beside the movie as a trailer,
# not a movie. HDR Demo's NFO names a YouTube trailer, which the servers list as a remote trailer.
make "$MEDIA/Movies/Test Pattern (2020)/Test Pattern (2020)-trailer.mkv" \
  -filter_complex "$(video 1280x720 24 15)" \
  -f lavfi -t 15 -i "sine=f=880:beep_factor=2:sample_rate=48000,aformat=channel_layouts=stereo" \
  -map '[v]' -map 0:a -c:v libx264 -preset veryfast -crf 32 -pix_fmt yuv420p -g 48 \
  -c:a aac -b:a 96k -metadata:s:a:0 language=eng -metadata title="Test Pattern Trailer" "${COMMON[@]}"

movie_nfo "$MEDIA/Movies/Test Pattern (2020)" "Test Pattern" 2020 Documentary \
  "actor:Ada Lumen|The Engineer" "actor:Rex Calder|The Signal" "director:Mira Okafor" "writer:Jon Vale"
movie_nfo "$MEDIA/Movies/HDR Demo (2021)" "HDR Demo" 2021 Documentary "actor:Ada Lumen|The Colourist" "director:Mira Okafor" \
  "trailer:plugin://plugin.video.youtube/?action=play_video&videoid=aqz-KE-bpKQ"
movie_nfo "$MEDIA/Movies/Plain MP4 (2019)" "Plain MP4" 2019 Documentary "actor:Rex Calder|Narrator"
for m in "Test Pattern|2020|1" "HDR Demo|2021|2" "Plain MP4|2019|3"; do
  IFS='|' read -r title year seed <<<"$m"
  art "$MEDIA/Movies/$title ($year)" "$seed"
done
show_meta "Test Show (2022)" "Test Show" 2022 4 Drama "actor:Ada Lumen|Captain Ray" "actor:Sam Ortiz|The Pilot"
show_meta "Other Show (2023)" "Other Show" 2023 5 Drama "actor:Sam Ortiz|The Host"
show_meta "Long Saga (2024)" "Long Saga" 2024 8 Drama "actor:Rex Calder|The Chronicler"

# Opt-in (ZEN_DOLBY_VISION=1): Dolby Vision movies in media-dv/, which only zen-jellyfin-dv mounts,
# so the shared servers keep their counts. HEVC Main10 2160p 24 fps, 30 s, EAC3 5.1, English SRT.
# x265 writes the RPU from dovi_tool into the stream; mkvmerge adds the DV configuration record,
# which ffmpeg drops when muxing a raw HEVC stream.
DV_MEDIA="$DIR/media-dv"
dolby_vision() { # profile title year seed
  local profile=$1 title=$2 year=$3 dir="$DV_MEDIA/Movies/$2 ($3)"
  local out="$dir/$2 ($3).mkv" work="$TMP/dv-$1" frames=720
  movie_nfo "$dir" "$title" "$year" Documentary
  art "$dir" "$4"
  if [[ -s "$out" ]]; then echo "exists  ${out#"$DIR"/}"; return; fi
  mkdir -p "$work" "$dir"
  printf '{"cm_version":"V40","length":%d,"source_min_pq":7,"source_max_pq":3079,
  "level6":{"max_display_mastering_luminance":1000,"min_display_mastering_luminance":1,"max_content_light_level":1000,"max_frame_average_light_level":400},
  "default_metadata_blocks":[{"Level1":{"min_pq":0,"max_pq":3079,"avg_pq":1229}}]}\n' "$frames" >"$work/rpu.json"
  dovi_tool generate -j "$work/rpu.json" -p "$profile" -o "$work/rpu.bin" >/dev/null
  local color=() # profile 5 carries IPTPQc2, which x265 signals itself
  # shellcheck disable=SC2054 # the commas are inside x265 values (--max-cll 1000,400)
  [[ "$profile" == 8.1 ]] && color=(--hdr10 --hdr10-opt --colorprim bt2020 --transfer smpte2084 --colormatrix bt2020nc
    --master-display "G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,1)" --max-cll 1000,400)
  ff -filter_complex "$(video 3840x2160 24 30)" -map '[v]' -pix_fmt yuv420p10le -f rawvideo - |
    x265 --input - --input-res 3840x2160 --fps 24 --input-depth 10 --input-csp i420 --frames "$frames" \
      --output-depth 10 --profile main10 --preset ultrafast --crf 36 --keyint 48 --repeat-headers \
      --vbv-bufsize 40000 --vbv-maxrate 40000 --log-level error --no-progress ${color[@]+"${color[@]}"} \
      --dolby-vision-profile "$profile" --dolby-vision-rpu "$work/rpu.bin" -o "$work/video.hevc"
  printf '1\n00:00:00,000 --> 00:00:05,000\nEnglish subtitle line 1 at 0 seconds\n\n2\n00:00:10,000 --> 00:00:15,000\nEnglish subtitle line 2 at 10 seconds\n\n3\n00:00:20,000 --> 00:00:25,000\nEnglish subtitle line 3 at 20 seconds\n' >"$work/en.srt"
  ff -f lavfi -t 30 -i "$SIX_CH" -i "$work/en.srt" -map 0:a -map 1:s -c:a eac3 -b:a 384k -c:s srt \
    -metadata:s:a:0 language=eng -metadata:s:s:0 language=eng -metadata:s:s:0 title="English SRT" \
    -disposition:s:0 0 "${COMMON[@]}" "$work/av.mka"
  mkvmerge -q --deterministic 1 --no-date --disable-track-statistics-tags -o "$work/out.mkv" --title "$title" \
    --default-duration 0:24fps "$work/video.hevc" "$work/av.mka"
  ffprobe -v error -select_streams v:0 -show_entries stream_side_data=dv_profile -of csv=p=0 "$work/out.mkv" | grep -qx "${profile%.*}" ||
    { echo "error: ${out#"$DIR"/} has no Dolby Vision configuration record" >&2; exit 1; }
  mv "$work/out.mkv" "$out"
  rm -rf "$work"
  echo "created ${out#"$DIR"/}"
}
if [[ "${ZEN_DOLBY_VISION:-}" == 1 ]]; then
  mkdir -p "$DV_MEDIA/Shows"
  dolby_vision 8.1 "Dolby Vision Demo" 2022 6
  dolby_vision 5 "Dolby Vision P5 Demo" 2023 7
  du -sh "$DV_MEDIA"
fi

rm -rf "$TMP"
du -sh "$MEDIA"
