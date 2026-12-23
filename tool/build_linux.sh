#!/usr/bin/env bash
# Builds the app for Linux, in a container, so that it runs from Ubuntu 22.04 and Debian 12 on, whatever this PC has.
# Extra arguments go to the build. It lands in apps/client/build/linux as a folder that runs wherever it is put.
# DEV_BRIDGE=http://127.0.0.1:8787 builds the development version: a separate app beside the real one, with settings of
# its own, that reports to tool/device/bridge.py. APP_SUFFIX=rig names another one.
set -euo pipefail
source "$(dirname "$0")/env.sh"
suffix=
if [[ -n ${DEV_BRIDGE:-} ]]; then
  suffix=${APP_SUFFIX:-dev}
  set -- "--dart-define=DEV_BRIDGE=$DEV_BRIDGE" "$@"
fi
"$root/tool/build_player.sh"
copy=$root/.toolchain/linux
copy_code "$copy"
docker run --rm --user "$(id -u):$(id -g)" \
  -v "$copy:/allsorts" -v "$OFFICIAL_FLUTTER_ROOT:$OFFICIAL_FLUTTER_ROOT" -v "$PUB_CACHE:$PUB_CACHE" \
  -e HOME=/tmp -e PUB_CACHE="$PUB_CACHE" -e FLUTTER_SUPPRESS_ANALYTICS=true -e APP_SUFFIX="$suffix" \
  -w /allsorts/apps/client "$linux_image" bash -euc '
    flutter=$1; shift
    "$flutter" pub get --enforce-lockfile
    "$flutter" build linux --no-pub --release --target lib/main_linux.dart "$@"' build "$flutter" "$@"
rsync -a --delete "$copy/apps/client/build/linux" "$root/apps/client/build/" --include='/linux/' --include='/linux/*/' --include='/linux/*/release/' --include='/linux/*/release/bundle/***' --exclude='*'
for bundle in "$root"/apps/client/build/linux/*/release/bundle; do
  cp -r "$root/.toolchain/player/lib" "$bundle/"
  cp -r "$root/.toolchain/player/licences" "$bundle/share/"
  # The LGPL asks to say what was changed, and to hand out the scripts that built it.
  cp "$root"/tool/toolchain/player{.sh,_mpv.patch} "$bundle/share/licences/"
  du -sh --apparent-size "$bundle"
done
