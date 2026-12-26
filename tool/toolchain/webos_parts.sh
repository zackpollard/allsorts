#!/usr/bin/env bash
# Fetches what the app for LG TVs is built with, and checks it. tool/setup.sh runs this. Safe to run again.
# The NDK comes with a contract, and installing it counts as agreeing. So a person reads that first, at
# https://github.com/lg-flutter-webos/ndk, and says so with WEBOS_NDK_ACCEPT_EULA=1.
set -euo pipefail
source "$(dirname "$0")/../env.sh"

# Says where the file of that name lies, once it is here and is the right one.
fetch_file() {
  local kind=$1 path=$2 sum=$3 file
  local -A repositories=([engine]=artifacts [ndk]=ndk)
  file=$WEBOS_NDK_ROOT/downloads/$path
  if [ ! -f "$file" ]; then
    mkdir -p "$(dirname "$file")"
    curl -fsSL "https://github.com/lg-flutter-webos/${repositories[$kind]}/releases/download/$path" -o "$file.part"
    mv "$file.part" "$file"
  fi
  echo "$sum  $file" | sha256sum -c --quiet >&2 || { echo "Remove $file and run this again." >&2; exit 1; }
  echo "$file"
}

if [ ! -d "$FLUTTER_WEBOS_ROOT" ]; then
  git clone https://github.com/lg-flutter-webos/flutter-webos.git "$FLUTTER_WEBOS_ROOT"
  git -C "$FLUTTER_WEBOS_ROOT" checkout --quiet --detach "$flutter_webos_commit"
fi
if [ "$(git -C "$FLUTTER_WEBOS_ROOT" rev-parse HEAD)" != "$flutter_webos_commit" ]; then
  echo "$FLUTTER_WEBOS_ROOT is not commit $flutter_webos_commit. Remove it and run this again."
  exit 1
fi
# The kit would fetch the newest Flutter by itself, and then the one it wants. Without its tag Flutter doesn't know its own
# version, and then no package fits it.
if [ ! -d "$FLUTTER_WEBOS_ROOT/flutter" ]; then
  git init --quiet "$FLUTTER_WEBOS_ROOT/flutter"
  git -C "$FLUTTER_WEBOS_ROOT/flutter" fetch --quiet --depth 1 https://github.com/flutter/flutter.git \
    "refs/tags/$flutter_webos_version:refs/tags/$flutter_webos_version"
  git -C "$FLUTTER_WEBOS_ROOT/flutter" checkout --quiet --detach "$flutter_webos_flutter_commit"
fi
"$FLUTTER_WEBOS_ROOT/flutter/bin/flutter" --version
docker build -t "$webos_image" -f "$root/tool/toolchain/webos.Dockerfile" "$root/tool/toolchain"

while read -r version kind path sum; do
  [ "$version" = "$webos_ndk_version" ] || continue
  if [ "$kind" = engine ]; then
    fetch_file "$kind" "$path" "$sum" >/dev/null
    continue
  fi

  [ ! -d "$WEBOS_NDK_ROOT/$version" ] || continue
  if [ "${WEBOS_NDK_ACCEPT_EULA:-}" != 1 ]; then
    echo "LG's NDK $version is missing. Read its contract at https://github.com/lg-flutter-webos/ndk. If you agree, run this with WEBOS_NDK_ACCEPT_EULA=1."
    exit 1
  fi
  file=$(fetch_file "$kind" "$path" "$sum")
  # It writes the place it is installed in into its files, and that would end up in the package.
  docker run --rm --network none --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$WEBOS_NDK_ROOT:/webos-ndk" "$webos_image" \
    bash "/webos-ndk/${file#"$WEBOS_NDK_ROOT/"}" -y -d "/webos-ndk/$version"
done < <(grep -v '^#' "$root/tool/toolchain/webos.txt")
