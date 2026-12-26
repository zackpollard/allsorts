# What the player has on every computer. Sourced by player.sh for Linux, windows_player.sh for Windows and
# mac_player.sh for Macs.

# Everything the app asks a server for, in lib/platform/shared/mpv/mpv_capabilities.dart. FFmpeg knows hundreds more, for
# games and cameras, and each one is a way in for a file that means harm.
files=matroska,mov,mpegts,avi,mpegps,flv,asf,ogg,wtv,rm,hls,mp3,flac,aac,wav,aiff,ape,wv,tta,ac3,eac3,dts,dtshd,truehd
video=h264,hevc,av1,libdav1d,vp9,vp8,mpeg2video,mpeg1video,mpeg4,msmpeg4v2,msmpeg4v3,vc1,wmv3,wmv2,wmv1,h263,flv,vp6f
video+=,theora,mjpeg,dvvideo,prores,rv40,rv30
sound=aac,aac_latm,ac3,eac3,dca,truehd,mlp,flac,alac,opus,vorbis,mp3float,mp2float,mp1float,wmav1,wmav2,wmapro
sound+=,wmalossless,ape,wavpack,tta,cook,pcm_s16le,pcm_s24le,pcm_s32le,pcm_s16be,pcm_s24be,pcm_f32le,pcm_u8,pcm_bluray
sound+=,pcm_dvd,pcm_alaw,pcm_mulaw
# Words that a file has inside, which the app draws. mpv itself reads styled ones.
words=subrip,text,movtext,webvtt
ffmpeg_options=(
  --enable-shared --disable-static --disable-autodetect --disable-programs --disable-doc --disable-debug
  --disable-avdevice --disable-encoders --disable-muxers --disable-demuxers --enable-demuxer="$files"
  --disable-decoders --enable-decoder="$video,$sound,$words" --disable-filters --enable-filter=bwdif
  --disable-protocols --enable-protocol=file,http,https,tcp,tls --enable-libdav1d --enable-zlib
)

# Downloads what a list names into folders of the same names.
fetch_sources() {
  local list=$1 into=$2 name sum address
  while read -r name _ sum address; do
    [[ $name != \#* ]] || continue
    curl -fsSL --retry 3 -o "$into/$name.tar" "$address"
    echo "$sum  $into/$name.tar" | sha256sum -c -
    mkdir "$into/$name"
    tar xf "$into/$name.tar" -C "$into/$name" --strip-components 1
  done <"$list"
}
