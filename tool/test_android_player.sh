#!/usr/bin/env bash
# Has the real player of Android play real videos on a device, and checks that it keeps what
# apps/client/test/players/player_promises.dart promises. It comes as an app of its own, which goes again in the end.
#   test_android_player.sh <device as adb calls it>
# TARGETS=android-x64 is for an emulator, as for tool/build_android.sh. Needs adb, and an ffmpeg with x264.
set -euo pipefail
source "$(dirname "$0")/env.sh"
device=$1
port=${VIDEO_PORT:-8917}
videos=$root/.toolchain/test-videos
app=io.github.zackpollard.everyfin.players
limit=600

"$root/tool/make_test_videos.sh" "$videos"
(cd "$videos" && find . -type f -name '*.*' ! -name list.txt -printf '%P\n' >list.txt)
APP_SUFFIX=players "$root/tool/build_android.sh" --target test/players/media3_app.dart \
  --dart-define=TEST_VIDEOS="http://127.0.0.1:$port/"

python3 -m http.server "$port" --bind 127.0.0.1 --directory "$videos" >/dev/null 2>&1 &
trap 'kill $!; adb -s "$device" uninstall $app >/dev/null; adb -s "$device" reverse --remove tcp:$port' EXIT
adb -s "$device" reverse "tcp:$port" "tcp:$port" >/dev/null
adb -s "$device" install -r "$root/apps/client/build/android/everyfin-players.apk" >/dev/null
adb -s "$device" logcat -c
adb -s "$device" shell am start -n "$app/io.github.zackpollard.everyfin.MainActivity" >/dev/null
# What the tests print comes with the name of Flutter, and ends with one of these.
for ((waited = 0; waited < limit; waited += 2)); do
  sleep 2
  log=$(adb -s "$device" logcat -d -v raw flutter:I '*:S')
  if grep -qE 'All tests passed!|Some tests failed\.' <<<"$log"; then
    break
  fi
done
echo "$log"
grep -q 'All tests passed!' <<<"$log"
