#!/usr/bin/env bash
# Builds the app for LG TVs with webOS 26 or later, in a container. Extra arguments go to the build. It lands in
# apps/client/build/webos. tool/setup.sh webos brings what this needs.
# DEV_BRIDGE=http://<pc>:8787 builds the development version: a separate app beside the real one, with settings of its own,
# that reports to tool/device/bridge.py and writes into a log on the TV. APP_SUFFIX=rig names another one, also without that.
# WINDOW_LOG=yes has that log hold all that the app and the window system of the TV say to each other.
# WITHOUT_PERMISSIONS=yes leaves out the list of what the app may ask the TV. With one, a TV with webOS 26 holds the app to it, and
# without it that TV says what it would answer to anybody.
# WINDOW_SIZE=3840x2160 asks for a window of that size instead of 1920x1080, to see on a TV what that brings and costs.
# WITH_FILES=<folder> puts the files in it beside the program.
# WEBOS_NDK_VERSION=12.0.0 builds for webOS 27 and later, and what LG's store takes. With 11.2.0 it is for the first TVs with
# webOS 26, if what is made with 11.4.0 does not open there. Each needs tool/setup.sh webos with the same version.
set -euo pipefail
source "$(dirname "$0")/env.sh"
engine=$(sed -nE "s/^$webos_ndk_version engine ([^ ]*arm-release\.zip) .*/\1/p" "$root/tool/toolchain/webos.txt")
for part in "$FLUTTER_WEBOS_ROOT" "$WEBOS_NDK_ROOT/$webos_ndk_version" "$WEBOS_NDK_ROOT/downloads/${engine:-of NDK $webos_ndk_version}"; do
  [ -e "$part" ] || { echo "$part is missing. tool/setup.sh webos brings it."; exit 1; }
done

copy=$root/.toolchain/webos
copy_code "$copy"
# This Flutter brings older packages along than the others do.
if [ "$webos_ndk_version" = 11.2.0 ]; then
  "$root/tool/toolchain/webos_older_flutter.sh" "$copy/apps/client"
else
  cp "$root/apps/client/webos/pubspec.lock" "$copy/apps/client/"
fi
if [[ -n ${WITH_FILES:-} ]]; then
  find "$WITH_FILES" -maxdepth 1 -type f -exec cp {} "$copy/apps/client/webos/meta/" \;
fi
suffix=${APP_SUFFIX:-${DEV_BRIDGE:+dev}}
if [[ -n $suffix ]]; then
  sed -i -E "s/(\"id\": \"[^\"]+)/\1.$suffix/; s/(\"title\": \"[^\"]+)/\1 ($suffix)/" "$copy/apps/client/webos/meta/appinfo.json"
  if [[ ${WINDOW_LOG:-} == yes ]]; then
    # The program puts all of this into its environment, and there the library for Wayland looks for it.
    sed -i '1a \  "WAYLAND_DEBUG": "1",' "$copy/apps/client/webos/meta/flutter-conf.json"
  fi
  if [[ -n ${DEV_BRIDGE:-} ]]; then
    set -- "--dart-define=DEV_BRIDGE=$DEV_BRIDGE" "$@"
  fi
elif [[ ${WITHOUT_PERMISSIONS:-} == yes ]]; then
  echo "WITHOUT_PERMISSIONS is only for development builds."
  exit 1
fi
[ -z "${WINDOW_SIZE:-}" ] || sed -i -E "s/(\"resolution\": \")[^\"]+/\1$WINDOW_SIZE/" "$copy/apps/client/webos/meta/appinfo.json"
docker run --rm --user "$(id -u):$(id -g)" --memory "${BUILD_MEMORY:-8g}" --cpus "${BUILD_CPUS:-6}" \
  -v "$copy:/everyfin" -v "$FLUTTER_WEBOS_ROOT:$FLUTTER_WEBOS_ROOT" -v "$WEBOS_NDK_ROOT:/webos-ndk:ro" -v "$PUB_CACHE:$PUB_CACHE" \
  -e HOME=/tmp -e PUB_CACHE="$PUB_CACHE" -e FLUTTER_SUPPRESS_ANALYTICS=true \
  -e WEBOS_FLUTTER_NDK_ENV="/webos-ndk/$webos_ndk_version/environment-setup-ca9v1-webosmllib32-linux-gnueabi" \
  -e WEBOS_ENGINE_LOCAL_PATH="/webos-ndk/downloads/$engine" -e WITHOUT_PERMISSIONS="${WITHOUT_PERMISSIONS:-}" \
  -w /everyfin/apps/client "$webos_image" bash -euc '
    flutter=$1; shift
    "$flutter" pub get --enforce-lockfile
    "$flutter" build webos --no-pub --release --target lib/main_webos.dart "$@"
    if [[ $WITHOUT_PERMISSIONS == yes ]]; then
      # The kit always writes the list, if need be an empty one.
      app=$(dirname "$(find build/webos -path "*/data/usr/palm/applications/*/appinfo.json")")
      sed -i -E "s/,\"requiredACG\":\[[^]]*\]//" "$app/appinfo.json"
      ares-package --no-minify "$app" -o "$(dirname "$(find build/webos -name "*.ipk")")"
    fi' build "$flutter_webos" "$@"
folder=$root/apps/client/build/webos
rm -rf "$folder"
mkdir -p "$folder"
find "$copy/apps/client/build/webos" -name '*.ipk' -exec cp {} "$folder/" \;
ls -l "$folder"
