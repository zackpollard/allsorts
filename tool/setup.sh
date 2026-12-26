#!/usr/bin/env bash
# Installs the pinned toolchain. Safe to run again. With "check" only what tool/check.sh needs, with "linux" only what
# tool/build_linux.sh does, with "android" only what tool/build_android.sh does, with "webos" only what tool/build_webos.sh
# does, and on a Mac with "macos" or "ios" only what tool/build_macos.sh or tool/build_ios.sh does. The part for LG is not
# in the whole, because it needs a person who agrees to a contract, see tool/toolchain/webos_parts.sh.
set -euo pipefail
source "$(dirname "$0")/env.sh"
part=${1:-all}
[ "$part" != webos ] || exec "$root/tool/toolchain/webos_parts.sh"

# A tag can be moved to other code later, so the commit counts.
fetch() {
  local address=$1 version=$2 commit=$3 folder=$4
  [ -d "$folder" ] || git clone --depth 1 --branch "$version" "$address" "$folder"
  if [ "$(git -C "$folder" rev-parse HEAD)" != "$commit" ]; then
    echo "$folder is not version $version. Remove it and run this again."
    exit 1
  fi
}

needs() { [ "$part" = all ] || [ "$part" = "$1" ]; }

if needs check; then
  fetch https://github.com/flutter-tizen/flutter-tizen.git "$flutter_tizen_version" "$flutter_tizen_commit" "$FLUTTER_TIZEN_ROOT"
  "$flutter_tizen" --version
fi
fetch https://github.com/flutter/flutter.git "$flutter_version" "$flutter_commit" "$OFFICIAL_FLUTTER_ROOT"
case $part in
macos) exec "$flutter" --no-version-check precache --macos --no-android --no-ios --no-web ;;
ios) exec "$flutter" --no-version-check precache --ios --no-android --no-macos --no-web ;;
esac
"$flutter" --version
if needs linux; then
  "$flutter" precache --linux --no-android --no-ios --no-web
  docker build -t "$linux_image" -f "$root/tool/toolchain/linux.Dockerfile" "$root/tool/toolchain"
fi
if needs android; then
  "$flutter" precache --android --no-linux --no-ios --no-web
  docker build -t "$android_image" -f "$root/tool/toolchain/android.Dockerfile" "$root/tool/toolchain"
fi
if [ "$part" = all ]; then
  docker build --build-arg "BUILDER_ID=$(id -u)" -t "$tizen_image" "$root/tool/toolchain"
fi
if needs check; then
  for package in packages/jellyfin_api packages/core packages/cast; do (cd "$root/$package" && "$dart" pub get --enforce-lockfile); done
  (cd "$root/apps/client" && "$flutter_tizen" pub get --enforce-lockfile)
fi
