#!/usr/bin/env bash
# Runs inside the container and makes the player of the app for Windows in /out, from player_sources.txt and
# windows_player_sources.txt. Like player.sh for Linux: only what can be had under the LGPL, and of that only what the app
# uses. Windows itself has what encrypts, plays sound, and tells the graphics chip to decode and to draw.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
source "$here/player_parts.sh"
work=$(mktemp -d)
made=$work/made
target=x86_64-w64-mingw32
jobs=${JOBS:-$(nproc)}

fetch_sources "$here/player_sources.txt" "$work"
fetch_sources "$here/windows_player_sources.txt" "$work"
mkdir "$work/bin"
ln -s "$work/meson/meson.py" "$work/bin/meson"
export PATH=$work/bin:$work/llvm-mingw/bin:$PATH PKG_CONFIG_LIBDIR=$made/lib/pkgconfig
# Nothing but our own libraries lies beside the program, so what C++ needs goes inside them.
rm "$work"/llvm-mingw/$target/lib/lib{c++,unwind,winpthread}.dll.a

cat >"$work/windows.ini" <<END
[binaries]
c = '$target-clang'
cpp = '$target-clang++'
ar = 'llvm-ar'
strip = 'llvm-strip'
windres = '$target-windres'
pkg-config = 'pkg-config'
nasm = 'nasm'
[host_machine]
system = 'windows'
cpu_family = 'x86_64'
cpu = 'x86_64'
endian = 'little'
END
build_meson() {
  local folder=$1; shift
  meson setup "$work/$folder/build" "$work/$folder" --cross-file "$work/windows.ini" --prefix "$made" --libdir lib \
    --buildtype release --auto-features disabled "$@"
  ninja -C "$work/$folder/build" -j "$jobs" install
}
build_cmake() {
  local folder=$1; shift
  cmake -S "$work/$folder" -B "$work/$folder/build" -G Ninja -Wno-dev -DCMAKE_SYSTEM_NAME=Windows \
    -DCMAKE_SYSTEM_PROCESSOR=x86_64 -DCMAKE_C_COMPILER=$target-clang -DCMAKE_CXX_COMPILER=$target-clang++ \
    -DCMAKE_RC_COMPILER=$target-windres -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$made" \
    -DCMAKE_FIND_ROOT_PATH="$made" "$@"
  ninja -C "$work/$folder/build" -j "$jobs" install
}

make -C "$work/zlib" -f win32/Makefile.gcc -j "$jobs" CC=$target-clang AR=llvm-ar RC=$target-windres \
  SHARED_MODE=0 prefix="$made" INCLUDE_PATH="$made/include" LIBRARY_PATH="$made/lib" BINARY_PATH="$made/bin" libz.a install
build_meson dav1d --default-library static -Denable_tools=false -Denable_tests=false
build_meson freetype --default-library static -Dzlib=none
build_meson fribidi --default-library static -Ddocs=false -Dbin=false -Dtests=false
build_meson harfbuzz --default-library static -Dfreetype=disabled -Dtests=disabled -Dutilities=disabled \
  -Dsubset=disabled -Draster=disabled -Dvector=disabled -Dgpu=disabled
build_meson libass --default-library static -Dasm=enabled -Drequire-system-font-provider=false
for part in glslang spirv-headers spirv-tools; do ln -sfn "$work/$part" "$work/shaderc/third_party/$part"; done
build_cmake shaderc -DSHADERC_SKIP_TESTS=ON -DSHADERC_SKIP_EXAMPLES=ON -DSHADERC_SKIP_COPYRIGHT_CHECK=ON \
  -DSPIRV_SKIP_EXECUTABLES=ON -DENABLE_GLSLANG_BINARIES=OFF
build_cmake spirv-cross -DSPIRV_CROSS_SHARED=ON -DSPIRV_CROSS_STATIC=OFF -DSPIRV_CROSS_CLI=OFF \
  -DSPIRV_CROSS_ENABLE_TESTS=OFF -DSPIRV_CROSS_ENABLE_CPP=OFF -DSPIRV_CROSS_ENABLE_MSL=OFF -DSPIRV_CROSS_ENABLE_REFLECT=OFF
# libplacebo names Vulkan's types even where it is built without.
cp -r "$work/vulkan-headers/include/." "$made/include/"
build_meson libplacebo -Ddemos=false -Ddovi=enabled -Dd3d11=enabled -Dshaderc=enabled
patch -d "$work/ffmpeg" -p1 <"$here/windows_player_ffmpeg.patch"
(cd "$work/ffmpeg" && ./configure --prefix="$made" --enable-cross-compile --target-os=mingw32 --arch=x86_64 \
  --cross-prefix=$target- --cc=$target-clang --cxx=$target-clang++ --pkg-config=pkg-config "${ffmpeg_options[@]}" \
  --enable-schannel --enable-d3d11va && make -j "$jobs" install)
patch -d "$work/mpv" -p1 <"$here/windows_player_mpv.patch"
build_meson mpv -Dgpl=false -Dcplayer=false -Dlibmpv=true -Dbuild-date=false -Dgl=disabled -Dd3d11=enabled \
  -Dshaderc=enabled -Dspirv-cross=enabled -Dd3d-hwaccel=enabled -Dwasapi=enabled -Dwin32-threads=enabled \
  -Dzlib=enabled -Dvector=enabled

mkdir -p /out/lib /out/licences
for file in "$made"/bin/*.dll; do
  [[ $file != */libSPIRV-Tools-shared.dll ]] || continue # Has nothing the others do not have inside them.
  llvm-strip --strip-unneeded -o "/out/lib/$(basename "$file")" "$file"
done

cat "$here/player_sources.txt" "$here/windows_player_sources.txt" >/out/licences/sources.txt
# The LGPL asks to say what was changed, and to hand out the scripts that built it.
cp "$here"/{player_parts.sh,windows_player{.sh,_ffmpeg.patch,_mpv.patch}} /out/licences/
# These two use libraries under the Apache licence, which version 3 of the LGPL allows. That one adds to the GPL.
lgpl3=("$work"/ffmpeg/COPYING.{LGPL,GPL}v3)
cat "$work/mpv/LICENSE.LGPL" "${lgpl3[@]}" >/out/licences/mpv.txt
cat "$work/libplacebo/LICENSE" "${lgpl3[@]}" >/out/licences/libplacebo.txt
cp "$work/ffmpeg/COPYING.LGPLv2.1" /out/licences/ffmpeg.txt
cp "$work/libass/COPYING" /out/licences/libass.txt
cp "$work/dav1d/COPYING" /out/licences/dav1d.txt
cp "$work/zlib/LICENSE" /out/licences/zlib.txt
cat "$work"/freetype/{LICENSE.TXT,docs/FTL.TXT} >/out/licences/freetype.txt
cp "$work/fribidi/COPYING" /out/licences/fribidi.txt
cp "$work/harfbuzz/COPYING" /out/licences/harfbuzz.txt
cp "$work/spirv-cross/LICENSE" /out/licences/spirv-cross.txt
cp "$work/shaderc/LICENSE" /out/licences/shaderc.txt
cp "$work/glslang/LICENSE.txt" /out/licences/glslang.txt
cp "$work/spirv-headers/LICENSE" /out/licences/spirv-headers.txt
cp "$work/spirv-tools/LICENSE" /out/licences/spirv-tools.txt
# What C and C++ need on Windows, which is inside each of them.
cat "$work"/llvm-mingw/{LICENSE.TXT,$target/share/mingw32/COPYING.MinGW-w64-runtime.txt} >/out/licences/llvm-mingw.txt
