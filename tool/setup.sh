#!/usr/bin/env bash
# Installs the pinned toolchain. Safe to run again.
set -euo pipefail
source "$(dirname "$0")/env.sh"
if [ ! -d "$FLUTTER_TIZEN_ROOT" ]; then
  git clone --depth 1 --branch "$flutter_tizen_version" https://github.com/flutter-tizen/flutter-tizen.git "$FLUTTER_TIZEN_ROOT"
fi
"$flutter" --version
docker build -t "$tizen_image" "$root/tool/toolchain"
for package in packages/jellyfin_api packages/core; do (cd "$root/$package" && "$dart" pub get); done
(cd "$root/apps/client" && "$flutter" pub get)
