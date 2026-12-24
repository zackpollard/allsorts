#!/usr/bin/env bash
# Has a real mpv play real videos, and checks that it keeps what apps/client/test/players/player_promises.dart promises.
# It takes the mpv of tool/build_player.sh, or else the one of this PC, and on a Mac that of tool/build_mac_player.sh.
# MPV_LIBRARY names another. The videos may also come from another computer, in .toolchain/test-videos.
# Ends with 77 where there is nothing to do it with, which tool/check.sh counts as skipped.
set -euo pipefail
source "$(dirname "$0")/env.sh"

find_library() {
  local own=$root/.toolchain/player/lib/libmpv.so.2
  if [ "$(uname)" = Darwin ]; then own=$root/.toolchain/mac_player/lib/libmpv.2.dylib; fi
  if [ -e "$own" ]; then
    echo "$own"
  elif command -v ldconfig >/dev/null; then
    ldconfig -p | awk '/libmpv\.so\.2 .*x86-64/ && !found++ {print $NF}'
  fi
}

export MPV_LIBRARY=${MPV_LIBRARY:-$(find_library)} TEST_VIDEOS=$root/.toolchain/test-videos
if [ -z "$MPV_LIBRARY" ]; then
  echo "Playing with a real mpv: there is none here. tool/build_player.sh makes one."
  exit 77
fi

made=$TEST_VIDEOS/made-by
if ! cmp -s "$root/tool/make_test_videos.sh" "$made"; then
  if ! ffmpeg -v error -encoders 2>/dev/null | grep libx264 >/dev/null; then
    echo "Playing with a real mpv: there is no ffmpeg with x264 here to make videos."
    exit 77
  fi
  "$root/tool/make_test_videos.sh" "$TEST_VIDEOS"
  cp "$root/tool/make_test_videos.sh" "$made"
fi
tester=$flutter_tizen code=$root
if [ ! -x "$tester" ]; then
  # Where only the app for Linux is built, there is just the other Flutter, and each needs a copy of the code to itself.
  tester=$flutter code=$root/.toolchain/players
  copy_code "$code"
  (cd "$code/apps/client" && "$tester" pub get --offline --enforce-lockfile)
fi
cd "$code/apps/client"
# A cache of its own, see tool/check.sh.
"$tester" test --no-pub --run-skipped --dart-define=TEST_CACHE=players test/players "$@"
