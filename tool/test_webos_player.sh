#!/usr/bin/env bash
# Makes an app that has the real player of an LG TV play real videos, and checks that it keeps what
# apps/client/test/players/player_promises.dart promises. The videos are in it, so the TV needs nothing from here.
# Install and start it with LG's tools. It takes two minutes. The log, with all that the TV was asked and said, is in
# appdata/log in the folder of the app, and ends with "All tests passed!" or "Some tests failed.".
# Needs what tool/build_webos.sh needs, and an ffmpeg with x264.
set -euo pipefail
source "$(dirname "$0")/env.sh"
videos=$root/.toolchain/test-videos

"$root/tool/make_test_videos.sh" "$videos"
APP_SUFFIX=players WITH_FILES=$videos "$root/tool/build_webos.sh" --target test/players/webos_app.dart "$@"
