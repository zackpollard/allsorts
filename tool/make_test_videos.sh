#!/usr/bin/env bash
# Makes the short videos that players are tried with. Needs openssl, and an ffmpeg with x264, which people have more often
# than us.
#   make_test_videos.sh <folder>
set -euo pipefail
mkdir -p "$1"
cd "$1"
make() { ffmpeg -v error -y "$@" </dev/null; }
picture() { echo "testsrc2=size=320x180:rate=25:duration=$1"; }
tone() { echo "sine=frequency=$1:sample_rate=48000:duration=$2"; }
x264=(-c:v libx264 -preset ultrafast -pix_fmt yuv420p)

# The places that a picture can be decoded from are far apart, so that a player has to work for a jump to land.
make -f lavfi -i "$(picture 20)" -f lavfi -i "$(tone 440 20)" -f lavfi -i "$(tone 880 20)" \
  -map 0 -map 1 -map 2 "${x264[@]}" -g 250 -c:a aac film.mkv
make -i film.mkv -t 2 -c copy short.mkv
# What says that it is in HDR, whatever it looks like.
make -f lavfi -i "$(picture 2)" "${x264[@]}" \
  -x264-params colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc hdr.mkv
# White up to its edges, in the shape of old films.
make -f lavfi -i color=white:size=320x240:rate=25:duration=2 "${x264[@]}" white.mkv
make -f lavfi -i "$(tone 440 2)" song.flac
make -f lavfi -i "$(picture 12)" -f lavfi -i "$(tone 440 12)" "${x264[@]}" -g 25 -c:a aac \
  -f hls -hls_time 1 -hls_list_size 0 -hls_playlist_type event -hls_segment_filename 'live%d.ts' live.m3u8
# A name for the picture that no decoder goes by.
sed 's#V_MPEG4/ISO/AVC#V_MPEG4/ISO/???#' film.mkv >unknown.mkv
head -c 100000 /dev/urandom >noise.mkv
# Sound that hardly any device has a decoder for.
make -i film.mkv -t 5 -map 0:v -map 0:a:0 -c:v copy -c:a truehd -strict -2 unheard.mkv
# Sound that Android's player does not know in such a file. It leaves that out without a word.
make -i short.mkv -map 0:v -map 0:a:0 "${x264[@]}" -c:a mp2 left-out.avi
make -i short.mkv -map 0:v -map 0:a:0 -c:v copy -c:a pcm_s24le left-out.mov
# As on a Blu-ray disc, where every packet has a clock in front.
make -i short.mkv -c copy -f mpegts -mpegts_m2ts_mode 1 disc.m2ts
# For a server that nobody vouches for.
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 -subj /CN=localhost \
  -addext subjectAltName=IP:127.0.0.1 -keyout key.pem -out certificate.pem 2>/dev/null
