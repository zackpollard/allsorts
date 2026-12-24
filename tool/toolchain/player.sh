#!/usr/bin/env bash
# Runs inside the container and makes the player of the app for Linux in /out, from player_sources.txt. Only what can be
# had under the LGPL, and of that only what the app uses: nothing that writes video, no scripts, no window of its own.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/player_parts.sh"
work=$(mktemp -d)
made=$work/made
export PKG_CONFIG_PATH=$made/lib/pkgconfig PATH=$work/bin:$PATH CXXFLAGS=-O2
# Ubuntu 22.04 has a newer way of measuring a diagonal than the oldest system the app itself starts on.
printf '__asm__(".symver %s,%s@GLIBC_2.2.5");\n' hypot hypot hypotf hypotf >"$work/older.h"
export CFLAGS="-O2 -I/usr/include/libdrm -include $work/older.h"
jobs=${JOBS:-$(nproc)}

fetch_sources "$here/player_sources.txt" "$work"
mkdir "$work/bin"
ln -s "$work/meson/meson.py" "$work/bin/meson"

build_meson() {
  local folder=$1; shift
  meson setup "$work/$folder/build" "$work/$folder" --prefix "$made" --libdir lib --buildtype release --auto-features disabled "$@"
  ninja -C "$work/$folder/build" -j "$jobs" install
}

make -C "$work/nv-codec-headers" PREFIX="$made" install
build_meson dav1d --default-library static -Denable_tools=false -Denable_tests=false
(cd "$work/libass" && ./configure --prefix="$made" --disable-shared --with-pic --disable-fontconfig \
  --disable-require-system-font-provider && make -j "$jobs" install)
build_meson libplacebo -Ddemos=false -Ddovi=enabled
(cd "$work/ffmpeg" && ./configure --prefix="$made" "${ffmpeg_options[@]}" --enable-gnutls --enable-libdrm \
  --enable-vaapi --enable-ffnvcodec --enable-nvdec && make -j "$jobs" install)
patch -d "$work/mpv" -p1 <"$here/player_mpv.patch"
build_meson mpv -Dgpl=false -Dcplayer=false -Dlibmpv=true -Dbuild-date=false -Dgl=enabled -Dplain-gl=enabled \
  -Degl=enabled -Dvaapi=enabled -Dvaapi-drm=enabled -Dcuda-hwaccel=enabled -Dcuda-interop=enabled -Dpulse=enabled \
  -Dalsa=enabled -Dzlib=enabled -Diconv=enabled -Dvector=enabled

mkdir -p /out/lib/stand-ins /out/licences
for file in "$made"/lib/*.so; do
  file=$(readlink -f "$file")
  name=$(patchelf --print-soname "$file")
  install -m 644 "$file" "/out/lib/$name"
  strip --strip-unneeded "/out/lib/$name"
  # They find each other wherever the app is put.
  patchelf --set-rpath '$ORIGIN' "/out/lib/$name"
done

# Not every desktop has these, and without one of them mpv would not even load. The app then takes one of ours, which has
# the same functions and says no to everything: the processor decodes, or there is no sound.
make_stand_in() {
  local library=$1 names=$2
  nm -D --with-symbol-versions --undefined-only /out/lib/*.so.* | awk '{print $2}' | grep -P "$names" | sort -u >"$work/names"
  awk -F@ '{print "long " $1 "(void) { return " ($1 ~ /_open$|^snd_device_name_hint$/ ? -19 : 0) "; }"}' "$work/names" >"$work/stand_in.c"
  awk -F@ '$2 {its[$2] = its[$2] $1 "; "} END {for (one in its) print one " { global: " its[one] "};"; if (!length(its)) print "{ global: *; };"}' "$work/names" >"$work/versions"
  gcc -O2 -shared -fPIC -Wl,-soname,"$library" -Wl,--version-script="$work/versions" -o "/out/lib/stand-ins/$library" "$work/stand_in.c"
  strip --strip-unneeded "/out/lib/stand-ins/$library"
}
make_stand_in libva.so.2 '^va[A-Z](?!etDisplayDRM)'
make_stand_in libva-drm.so.2 '^vaGetDisplayDRM$'
make_stand_in libpulse.so.0 '^pa_'
make_stand_in libasound.so.2 '^snd_'

# Flutter draws through this one, and Debian and Ubuntu leave it out of what a graphics driver needs. Ours has the driver
# find each function. A copy of the real one would not do: its parts only get along with others of the same version.
{
  echo 'void* eglGetProcAddress(const char*);'
  grep -ohP 'GL_APIENTRY \Kgl\w+' /usr/include/GLES3/gl32.h | sort -u | while read -r name; do
    echo "static void* find_$name(void) { return eglGetProcAddress(\"$name\"); }"
    echo "void $name(void) __attribute__((ifunc(\"find_$name\")));"
  done
} >"$work/gles.c"
gcc -O2 -s -shared -fPIC -Wl,-soname,libGLESv2.so.2 -o /out/lib/stand-ins/libGLESv2.so.2 "$work/gles.c" -lEGL

cp "$here/player_sources.txt" /out/licences/sources.txt
cp "$work/mpv/LICENSE.LGPL" /out/licences/mpv.txt
cp "$work/ffmpeg/COPYING.LGPLv2.1" /out/licences/ffmpeg.txt
cp "$work/libplacebo/LICENSE" /out/licences/libplacebo.txt
cp "$work/libass/COPYING" /out/licences/libass.txt
cp "$work/dav1d/COPYING" /out/licences/dav1d.txt
# This one has it at the top of its files only.
sed '/\*\//q' "$work/nv-codec-headers/include/ffnvcodec/dynlink_cuviddec.h" >/out/licences/nv-codec-headers.txt
