#!/usr/bin/env bash
# Builds mpv and FFmpeg for the app on Linux, in a container, from the sources in tool/toolchain/player_sources.txt. That
# takes some minutes, so it is only done again once something about it has changed. It lands in .toolchain/player.
set -euo pipefail
source "$(dirname "$0")/env.sh"
recipe=$root/tool/toolchain
made=$root/.toolchain/player
version=$(cat "$recipe"/player* | sha256sum | cut -d ' ' -f 1)
if [ "$(cat "$made/version" 2>/dev/null)" = "$version" ]; then exit; fi

docker build -t "$player_image" -f "$recipe/player.Dockerfile" "$recipe"
rm -rf "$made"
mkdir -p "$made"
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$recipe:/recipe:ro" -v "$made:/out" \
  "$player_image" bash /recipe/player.sh
echo "$version" >"$made/version"
