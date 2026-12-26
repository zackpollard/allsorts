#!/usr/bin/env bash
# Makes the short videos that players are tried with. Needs openssl, and an ffmpeg with x264, which people have more often
# than us.
#   make_test_videos.sh <folder> [mkv|mp4]    mp4 is for players that know nothing else
set -euo pipefail
mkdir -p "$1"
cd "$1"
kind=${2:-mkv}
make() { ffmpeg -v error -y "$@" </dev/null; }
picture() { echo "testsrc2=size=320x180:rate=25:duration=$1"; }
tone() { echo "sine=frequency=$1:sample_rate=48000:duration=$2"; }
x264=(-c:v libx264 -preset ultrafast -pix_fmt yuv420p)

# The places that a picture can be decoded from are far apart, so that a player has to work for a jump to land. An MP4
# says what is in it at its end, if not told otherwise, and then half of one plays nowhere.
make -f lavfi -i "$(picture 20)" -f lavfi -i "$(tone 440 20)" -f lavfi -i "$(tone 880 20)" \
  -map 0 -map 1 -map 2 "${x264[@]}" -g 250 -c:a aac -movflags +faststart "film.$kind"
make -i "film.$kind" -t 2 -c copy "short.$kind"
if [ "$kind" = mkv ]; then
  # Two subtitles, one without a look and one with.
  cat >words.srt <<'WORDS'
1
00:00:02,000 --> 00:00:06,000
Good <i>morning</i>

2
00:00:09,000 --> 00:00:12,000
<font color="#ff8000">Good & <b>bright</b></font> evening
WORDS
  cat >words.ass <<'WORDS'
[Script Info]
ScriptType: v4.00+

[V4+ Styles]
Format: Name, Fontname, Fontsize, Alignment
Style: Sign,Arial,40,8

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 3,0:00:02.00,0:00:06.00,Sign,,0,0,0,,Bakery, open
Dialogue: 3,0:00:02.00,0:00:06.00,Sign,,0,0,0,,{\i1}Come in
WORDS
  make -i film.mkv -i words.srt -i words.ass -map 0 -map 1 -map 2 -c copy \
    -metadata:s:s:0 language=eng -metadata:s:s:1 language=dan subtitles.mkv
fi
# What says that it is in HDR, whatever it looks like.
make -f lavfi -i "$(picture 2)" "${x264[@]}" \
  -x264-params colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc "hdr.$kind"
# White up to its edges, in the shape of old films.
make -f lavfi -i color=white:size=320x240:rate=25:duration=2 "${x264[@]}" "white.$kind"
make -f lavfi -i "$(tone 440 2)" song.flac
make -f lavfi -i "$(picture 12)" -f lavfi -i "$(tone 440 12)" "${x264[@]}" -g 25 -c:a aac \
  -f hls -hls_time 1 -hls_list_size 0 -hls_playlist_type event -hls_segment_filename 'live%d.ts' live.m3u8
# A name for the picture that no decoder goes by.
sed 's#V_MPEG4/ISO/AVC#V_MPEG4/ISO/???#; s#avc1#????#g' "film.$kind" >"unknown.$kind"
head -c 100000 /dev/urandom >"noise.$kind"
# Sound that hardly any device has a decoder for.
make -i "film.$kind" -t 5 -map 0:v -map 0:a:0 -c:v copy -c:a truehd -strict -2 "unheard.$kind"
if [ "$kind" = mp4 ]; then
  # Of this one Apple's player says nothing at all, and of the picture here it says that it could decode it.
  make -i film.mp4 -t 5 -map 0:v -map 0:a:0 -c:v copy -c:a libmp3lame undeclared.mp4
  make -stream_loop 29 -i short.mp4 -map 0:v -map 0:a:0 -c:v libx264 -preset ultrafast -pix_fmt yuv420p10le \
    -c:a copy dark.mp4
  # More than any player gathers beforehand, with a whole picture every 20 seconds. What is in it is said at its end.
  make -stream_loop 9 -i film.mp4 -map 0 "${x264[@]}" -g 500 -c:a copy long.mp4
fi
# Sound that Android's player does not know in such a file. It leaves that out without a word.
make -i "short.$kind" -map 0:v -map 0:a:0 "${x264[@]}" -c:a mp2 left-out.avi
make -i "short.$kind" -map 0:v -map 0:a:0 -c:v copy -c:a pcm_s24le left-out.mov
# As on a Blu-ray disc, where every packet has a clock in front.
make -i "short.$kind" -c copy -f mpegts -mpegts_m2ts_mode 1 disc.m2ts
# For a server that nobody vouches for.
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 -subj /CN=localhost \
  -addext subjectAltName=IP:127.0.0.1 -keyout key.pem -out certificate.pem 2>/dev/null
