#!/usr/bin/env bash
# Builds the TV app. Extra arguments go to the build, such as --dart-define=DEV_BRIDGE=http://<pc>:8787
set -euo pipefail
source "$(dirname "$0")/env.sh"
sdk=/home/builder/tizen-sdk
docker run --rm --cap-add IPC_LOCK \
  -v "$root:$root" -v "$FLUTTER_TIZEN_ROOT:$FLUTTER_TIZEN_ROOT" -v "$PUB_CACHE:$PUB_CACHE" \
  -e PUB_CACHE="$PUB_CACHE" -e FLUTTER_SUPPRESS_ANALYTICS=true \
  -e PATH="$FLUTTER_TIZEN_ROOT/bin:$sdk/tools:$sdk/tools/ide/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/share/dotnet" \
  -w "$root/apps/client" "$tizen_image" bash "$root/tool/toolchain/package.sh" --release --target-arch arm "$@"
ls -la "$root"/apps/client/build/tizen/tpk/*.tpk
