#!/usr/bin/env bash
# Has Apple's player play real videos on a simulated iPhone, and checks that it keeps what
# apps/client/test/players/player_promises.dart promises. It comes as an app of its own, which goes again in the end.
# MAC and MAC_FOLDER are the same as for tool/build_ios.sh. The device has to be there: tool/device/ios.sh iphone boot.
# Needs an ffmpeg with x264, on this computer.
set -euo pipefail
source "$(dirname "$0")/env.sh"
port=${VIDEO_PORT:-8917}
videos=$root/.toolchain/test-videos-mp4
export APP_SUFFIX=players
device() { "$root/tool/device/ios.sh" iphone "$@"; }

"$root/tool/make_test_videos.sh" "$videos" mp4
(cd "$videos" && ls -p | grep -v -e / -e list.txt >list.txt)
# It needs no bridge, but only builds for development may have a name of their own.
DEV_BRIDGE=none "$root/tool/build_ios.sh" simulator --target test/players/avplayer_app.dart \
  --dart-define=TEST_VIDEOS="http://127.0.0.1:$port/"

python3 -m http.server "$port" --bind 127.0.0.1 --directory "$videos" >/dev/null 2>&1 &
helpers=($!)
trap 'kill "${helpers[@]}"; device remove' EXIT
if [[ -n ${MAC:-} ]]; then
  # Not through a connection that is shared and outlives this.
  ssh -N -o ControlPath=none -o ExitOnForwardFailure=yes -R "$port:127.0.0.1:$port" "$MAC" </dev/null &
  helpers+=($!)
fi
device install
# It ends when it is through.
device simctl launch --console --terminate-running-process DEVICE io.github.zackpollard.everyfin.players 2>&1 |
  awk '{ print; fflush() } /All tests passed!/ { passed = 1 } END { exit !passed }'
