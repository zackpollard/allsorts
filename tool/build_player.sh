#!/usr/bin/env bash
# Builds mpv and FFmpeg for the app on a computer, in a container: tool/build_player.sh [windows], and without a word the
# one for Linux. The sources are in tool/toolchain/player_sources.txt, and windows_player_sources.txt has what Windows needs
# besides. That takes some minutes, so it is only done again once something about it has changed. It lands in
# .toolchain/player or .toolchain/windows_player.
set -euo pipefail
source "$(dirname "$0")/env.sh"
recipe=$root/tool/toolchain
name=player image=$player_image files=("$recipe"/player*)
if [ "${1:-}" = windows ]; then
  name=windows_player image=$windows_player_image files=("$recipe"/{player_parts.sh,player_sources.txt,windows_player*})
fi
made=$root/.toolchain/$name
version=$(cat "${files[@]}" | sha256sum | cut -d ' ' -f 1)
if [ "$(cat "$made/version" 2>/dev/null)" = "$version" ]; then exit; fi

docker build -t "$image" -f "$recipe/$name.Dockerfile" "$recipe"
rm -rf "$made"
mkdir -p "$made"
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$recipe:/recipe:ro" -v "$made:/out" \
  "$image" bash "/recipe/$name.sh"
echo "$version" >"$made/version"
