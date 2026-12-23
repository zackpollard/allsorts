#!/usr/bin/env bash
# Installs the pinned toolchain. Safe to run again.
set -euo pipefail
source "$(dirname "$0")/env.sh"

# A tag can be moved to other code later, so the commit counts.
fetch() {
  local address=$1 version=$2 commit=$3 folder=$4
  [ -d "$folder" ] || git clone --depth 1 --branch "$version" "$address" "$folder"
  if [ "$(git -C "$folder" rev-parse HEAD)" != "$commit" ]; then
    echo "$folder is not version $version. Remove it and run this again."
    exit 1
  fi
}

fetch https://github.com/flutter-tizen/flutter-tizen.git "$flutter_tizen_version" "$flutter_tizen_commit" "$FLUTTER_TIZEN_ROOT"
fetch https://github.com/flutter/flutter.git "$flutter_version" "$flutter_commit" "$OFFICIAL_FLUTTER_ROOT"
"$flutter_tizen" --version
"$flutter" --version
docker build -t "$tizen_image" "$root/tool/toolchain"
for package in packages/jellyfin_api packages/core; do (cd "$root/$package" && "$dart" pub get --enforce-lockfile); done
(cd "$root/apps/client" && "$flutter_tizen" pub get --enforce-lockfile)
