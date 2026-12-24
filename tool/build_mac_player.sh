#!/usr/bin/env bash
# Builds mpv and FFmpeg for the app on a Mac, on such a Mac with Xcode, as tool/toolchain/mac_player.sh says. That takes a
# few minutes, so it is only done again once something about it has changed. It lands in .toolchain/mac_player.
set -euo pipefail
source "$(dirname "$0")/env.sh"
recipe=$root/tool/toolchain
made=$root/.toolchain/mac_player
version=$(cat "$recipe"/{player_parts.sh,player_sources.txt,mac_player*} | shasum -a 256 | cut -d ' ' -f 1)
if [[ $(cat "$made/version" 2>/dev/null) == "$version" ]]; then exit; fi

rm -rf "$made"
bash "$recipe/mac_player.sh" "$made"
echo "$version" >"$made/version"
