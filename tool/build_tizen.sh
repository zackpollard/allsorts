#!/usr/bin/env bash
# Builds the TV app. Extra arguments go to the build.
# DEV_BRIDGE=http://<pc>:8787 builds the development version: a separate app beside the real one,
# with settings of its own, that reports to tool/device/bridge.py. APP_SUFFIX=rig names another
# one, for tests that must not disturb a person using the first.
# PLACE is the folder the code seems to be in while it is built, because its name ends up in the package.
set -euo pipefail
source "$(dirname "$0")/env.sh"
sdk=/home/builder/tizen-sdk
place=${PLACE:-$root}
manifest=$root/apps/client/tizen/tizen-manifest.xml
used=$manifest
if [[ -n ${DEV_BRIDGE:-} ]]; then
  mkdir -p "$root/.toolchain"
  suffix=${APP_SUFFIX:-dev}
  used=$root/.toolchain/tizen-manifest.$suffix.xml
  sed -E "s/(package|appid)=\"([^\"]+)\"/\1=\"\2.$suffix\"/; s/<label>(.*)<\/label>/<label>\1 ($suffix)<\/label>/" "$manifest" >"$used"
  set -- "--dart-define=DEV_BRIDGE=$DEV_BRIDGE" "$@"
fi
# What was compiled earlier has the names of the folders of that time inside.
earlier=$FLUTTER_TIZEN_ROOT/embedding/csharp/Tizen.Flutter.Embedding/obj
mkdir -p "$earlier"
docker run --rm --cap-add IPC_LOCK --mount "type=tmpfs,destination=$earlier,tmpfs-mode=1777" \
  -v "$root:$place" -v "$used:$place/${manifest#"$root"/}:ro" -v "$FLUTTER_TIZEN_ROOT:$FLUTTER_TIZEN_ROOT" -v "$PUB_CACHE:$PUB_CACHE" \
  -e PUB_CACHE="$PUB_CACHE" -e FLUTTER_SUPPRESS_ANALYTICS=true \
  -e DebugType=none -e PathMap="$FLUTTER_TIZEN_ROOT=/flutter-tizen,$place=/everyfin" \
  -e PATH="$FLUTTER_TIZEN_ROOT/bin:$sdk/tools:$sdk/tools/ide/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/share/dotnet" \
  -w "$place/apps/client" "$tizen_image" bash "$place/tool/toolchain/package.sh" --release --target-arch arm --target lib/main_tizen.dart "$@"
ls -lat "$root"/apps/client/build/tizen/tpk/*.tpk | head -1
