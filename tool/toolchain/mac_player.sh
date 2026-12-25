#!/usr/bin/env bash
# Runs on a Mac with Xcode and makes the player of the app for the Mac in the folder it is given, from player_sources.txt
# and mac_player_sources.txt. Like player.sh for Linux: only what can be had under the LGPL, and of that only what the app
# uses. macOS itself has what decodes with the graphics chip, draws, plays sound and knows whom to trust.
#   mac_player.sh <folder>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/player_parts.sh"
out=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/player.XXXXXX")
[ -n "${KEEP_WORK:-}" ] || trap 'rm -rf "$work"' EXIT
# The libraries keep the place they were made for in their texts, and that is nobody's business. So they are made for one
# that does not exist.
prefix=/everyfin
export DESTDIR=$work/root
made=$DESTDIR$prefix
# The oldest macOS that the app runs on.
export MACOSX_DEPLOYMENT_TARGET=12.0
jobs=${JOBS:-$(sysctl -n hw.ncpu)}

fetch_sources "$here/player_sources.txt" "$work"
fetch_sources "$here/mac_player_sources.txt" "$work"
mkdir "$work/bin"
ln -s "$work/python/bin/python3" "$work/bin/python3"
ln -s "$work/meson/meson.py" "$work/bin/meson"
export PATH=$work/bin:/usr/bin:/bin:/usr/sbin:/sbin PYTHONPATH=$work/jinja2/src:$work/markupsafe/src
export PKG_CONFIG_LIBDIR=$made/lib/pkgconfig CPATH=$made/include
(cd "$work/ninja" && python3 configure.py --bootstrap && ln -s "$PWD/ninja" "$work/bin/")

build_meson() {
  local folder=$1; shift
  meson setup "$work/$folder/build" "$work/$folder" --prefix "$prefix" --libdir lib --buildtype release --auto-features disabled "$@"
  ninja -C "$work/$folder/build" -j "$jobs" install
}

# Without these two it would take our libraries for those that every compiler finds.
build_meson pkgconf --default-library static -Dwith-system-libdir=/usr/lib -Dwith-system-includedir=/usr/include
# What we build and do not hand out by itself goes into the libraries that need it. Everything is where it lies, and not
# where it was made for.
printf '#!/bin/sh\nexec "%s" --static --define-prefix "$@"\n' "$work/pkgconf/build/pkgconf" >"$work/bin/pkg-config"
chmod +x "$work/bin/pkg-config"
# The one of macOS knows no TLS 1.3, and its settings are not for this one.
(cd "$work/openssl" && ./Configure darwin64-arm64-cc --prefix="$prefix" --libdir=lib --openssldir=/etc/ssl no-shared \
  no-apps no-docs no-tests no-module no-engine no-legacy no-autoload-config no-comp no-dtls && \
  make -j "$jobs" && make DESTDIR="$DESTDIR" install_sw)
build_meson dav1d --default-library static -Denable_tools=false -Denable_tests=false
build_meson freetype --default-library static -Dzlib=none
build_meson fribidi --default-library static -Ddocs=false -Dbin=false -Dtests=false
build_meson harfbuzz --default-library static -Dfreetype=disabled -Dtests=disabled -Dutilities=disabled \
  -Dsubset=disabled -Draster=disabled -Dvector=disabled -Dgpu=disabled
build_meson libass --default-library static -Dasm=enabled -Drequire-system-font-provider=false
# C++ on the oldest macOS cannot read numbers with a point in them.
cp -r "$work/fast-float/include" "$work/libplacebo/3rdparty/fast_float/"
# libplacebo names Vulkan's types even where it is built without.
cp -r "$work/vulkan-headers/include/." "$made/include/"
build_meson libplacebo -Ddemos=false -Ddovi=enabled
patch -d "$work/ffmpeg" -p1 <"$here/mac_player_ffmpeg.patch"
# With VideoToolbox comes a kind of ProRes that only cameras write.
(cd "$work/ffmpeg" && ./configure --prefix="$prefix" --cc=clang "${ffmpeg_options[@]}" --enable-openssl \
  --enable-videotoolbox --disable-hwaccel=prores_raw_videotoolbox \
  --extra-ldflags='-framework Security -framework CoreFoundation -Wl,-dead_strip_dylibs' && make -j "$jobs" install)
patch -d "$work/mpv" -p1 <"$here/mac_player_mpv.patch"
# Whatever is missing has to stop this here. Otherwise it ends the app, on the day that someone needs it.
build_meson mpv -Db_lundef=true '-Dc_link_args=-framework IOSurface' -Dgpl=false -Dcplayer=false -Dlibmpv=true \
  -Dbuild-date=false -Dgl=enabled -Dgl-cocoa=enabled -Dplain-gl=enabled -Dvideotoolbox-gl=enabled -Dcoreaudio=enabled \
  -Dzlib=enabled -Diconv=enabled -Dvector=enabled

mkdir -p "$out"/{lib,licences}
for file in "$made"/lib/*.dylib; do
  [[ ! -L $file || $(readlink "$file") != */* ]] || continue
  name=$(basename "$(otool -D "$file" | tail -1)")
  [[ ! -e $out/lib/$name ]] || continue
  install -m 644 "$file" "$out/lib/$name"
  strip -x "$out/lib/$name"
  # They find each other wherever the app is put.
  changes=(-id "@loader_path/$name")
  while read -r other _; do
    changes+=(-change "$other" "@loader_path/$(basename "$other")")
  done < <(otool -L "$file" | grep "$prefix/")
  install_name_tool "${changes[@]}" "$out/lib/$name" 2>/dev/null
  codesign --force --sign - "$out/lib/$name"
done
if grep -lF "$work" "$out"/lib/*; then
  echo "The files above name the Mac that they were built on"
  exit 1
fi

cat "$here/player_sources.txt" "$here/mac_player_sources.txt" >"$out/licences/sources.txt"
cp "$work/mpv/LICENSE.LGPL" "$out/licences/mpv.txt"
# It has OpenSSL inside, whose Apache licence goes with version 3 of the LGPL only. That one adds to the GPL.
cat "$work"/ffmpeg/COPYING.{LGPLv2.1,LGPLv3,GPLv3} >"$out/licences/ffmpeg.txt"
cp "$work/libplacebo/LICENSE" "$out/licences/libplacebo.txt"
cp "$work/libass/COPYING" "$out/licences/libass.txt"
cp "$work/dav1d/COPYING" "$out/licences/dav1d.txt"
cp "$work/openssl/LICENSE.txt" "$out/licences/openssl.txt"
cat "$work"/freetype/{LICENSE.TXT,docs/FTL.TXT} >"$out/licences/freetype.txt"
cp "$work/fribidi/COPYING" "$out/licences/fribidi.txt"
cp "$work/harfbuzz/COPYING" "$out/licences/harfbuzz.txt"
cp "$work/fast-float/LICENSE-MIT" "$out/licences/fast-float.txt"
