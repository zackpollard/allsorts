#!/usr/bin/env bash
# Builds the TV app. Extra arguments go to the build.
# DEV_BRIDGE=http://<pc>:8787 builds the development version: a separate app beside the real one,
# with settings of its own, that reports to tool/device/bridge.py. APP_SUFFIX=rig names another
# one, for tests that must not disturb a person using the first.
set -euo pipefail
source "$(dirname "$0")/env.sh"
sdk=/home/builder/tizen-sdk
manifest=$root/apps/client/tizen/tizen-manifest.xml
used=$manifest
if [[ -n ${DEV_BRIDGE:-} ]]; then
  mkdir -p "$root/.toolchain"
  suffix=${APP_SUFFIX:-dev}
  used=$root/.toolchain/tizen-manifest.$suffix.xml
  sed -E "s/(package|appid)=\"([^\"]+)\"/\1=\"\2.$suffix\"/; s/<label>(.*)<\/label>/<label>\1 ($suffix)<\/label>/" "$manifest" >"$used"
  set -- "--dart-define=DEV_BRIDGE=$DEV_BRIDGE" "$@"
fi
docker run --rm --cap-add IPC_LOCK \
  -v "$root:$root" -v "$used:$manifest:ro" -v "$FLUTTER_TIZEN_ROOT:$FLUTTER_TIZEN_ROOT" -v "$PUB_CACHE:$PUB_CACHE" \
  -e PUB_CACHE="$PUB_CACHE" -e FLUTTER_SUPPRESS_ANALYTICS=true \
  -e PATH="$FLUTTER_TIZEN_ROOT/bin:$sdk/tools:$sdk/tools/ide/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/share/dotnet" \
  -w "$root/apps/client" "$tizen_image" bash "$root/tool/toolchain/package.sh" --release --target-arch arm "$@"
ls -lat "$root"/apps/client/build/tizen/tpk/*.tpk | head -1
