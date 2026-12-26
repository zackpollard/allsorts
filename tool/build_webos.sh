#!/usr/bin/env bash
# Builds the app for LG TVs with webOS 26 or later, in a container. Extra arguments go to the build. It lands in
# apps/client/build/webos. tool/setup.sh webos brings what this needs.
# DEV_BRIDGE=http://<pc>:8787 builds the development version: a separate app beside the real one, with settings of its own,
# that reports to tool/device/bridge.py and writes into a log on the TV. APP_SUFFIX=rig names another one. WINDOW_LOG=yes has
# that log hold all that the app and the window system of the TV say to each other.
# WEBOS_NDK_VERSION=12.0.0 builds for webOS 27 and later, and what LG's store takes.
set -euo pipefail
source "$(dirname "$0")/env.sh"
engine=$(sed -nE "s/^$webos_ndk_version engine ([^ ]*arm-release\.zip) .*/\1/p" "$root/tool/toolchain/webos.txt")
for part in "$FLUTTER_WEBOS_ROOT" "$WEBOS_NDK_ROOT/$webos_ndk_version" "$WEBOS_NDK_ROOT/downloads/${engine:-of NDK $webos_ndk_version}"; do
  [ -e "$part" ] || { echo "$part is missing. tool/setup.sh webos brings it."; exit 1; }
done

copy=$root/.toolchain/webos
copy_code "$copy"
# This Flutter brings older packages along than the others do.
cp "$root/apps/client/webos/pubspec.lock" "$copy/apps/client/"
if [[ -n ${DEV_BRIDGE:-} ]]; then
  suffix=${APP_SUFFIX:-dev}
  sed -i -E "s/(\"id\": \"[^\"]+)/\1.$suffix/; s/(\"title\": \"[^\"]+)/\1 ($suffix)/" "$copy/apps/client/webos/meta/appinfo.json"
  if [[ ${WINDOW_LOG:-} == yes ]]; then
    # The program puts all of this into its environment, and there the library for Wayland looks for it.
    sed -i '1a \  "WAYLAND_DEBUG": "1",' "$copy/apps/client/webos/meta/flutter-conf.json"
  fi
  set -- "--dart-define=DEV_BRIDGE=$DEV_BRIDGE" "$@"
fi
docker run --rm --user "$(id -u):$(id -g)" --memory "${BUILD_MEMORY:-8g}" --cpus "${BUILD_CPUS:-6}" \
  -v "$copy:/everyfin" -v "$FLUTTER_WEBOS_ROOT:$FLUTTER_WEBOS_ROOT" -v "$WEBOS_NDK_ROOT:/webos-ndk:ro" -v "$PUB_CACHE:$PUB_CACHE" \
  -e HOME=/tmp -e PUB_CACHE="$PUB_CACHE" -e FLUTTER_SUPPRESS_ANALYTICS=true \
  -e WEBOS_FLUTTER_NDK_ENV="/webos-ndk/$webos_ndk_version/environment-setup-ca9v1-webosmllib32-linux-gnueabi" \
  -e WEBOS_ENGINE_LOCAL_PATH="/webos-ndk/downloads/$engine" \
  -w /everyfin/apps/client "$webos_image" bash -euc '
    flutter=$1; shift
    "$flutter" pub get --enforce-lockfile
    "$flutter" build webos --no-pub --release --target lib/main_webos.dart "$@"' build "$flutter_webos" "$@"
folder=$root/apps/client/build/webos
rm -rf "$folder"
mkdir -p "$folder"
find "$copy/apps/client/build/webos" -name '*.ipk' -exec cp {} "$folder/" \;
ls -l "$folder"
