#!/usr/bin/env bash
# Runs the package for an LG TV on this PC, without a TV and without a window: tool/device/webos_on_pc.sh <package> <step>...
# It shows what the app and LG's engine do, not what a TV does: the TV around them is pretended. Films play by the clock, without
# a picture or sound: in pictures there is green where the TV would show them.
# What was written down and the pictures land in .toolchain/webos_on_pc. Steps:
#   back ok up down left right red green yellow blue channelup channeldown guide play pause stop rewind forward 0 to 9
#                     a button of the remote. Any other number is the code of one
#   move:"<x> <y>", click, wheel:<steps>    the pointer of the remote
#   type:<text>       from the keyboard on the screen, once a text field has asked for it
#   hide, show        another app in front, and back
#   again             the app is started while it runs
#   close, start      the TV closes the app, somebody starts it again
#   film:"<rules>"    what is in the next film and how the TV behaves, as described in apps/client/test/stand_ins/ndl_media.cc
#   bus:"<method> <json>"   an answer of the TV to what the app asked on its bus
#   wait:<seconds>, shot:<name>             it takes about 8 seconds until the first page is there
# What the services of the TV answer is in tool/device/webos_on_pc/answers.txt. ANSWERS=<file> takes another one, for another TV.
# REAL_FILMS=yes has mpv decode the films, without showing them, so that they end and fail as they are. The rules count for nothing then.
# NETWORK=<network of docker> lets the app reach a test server. Otherwise it has none. KEEP=yes goes on with the data of the
# last time. SWITCHES='{"enable-impeller":true}' starts the engine with these. WAYLAND_DEBUG=1 writes down all that the app and
# the window system say. PATIENCE=<seconds> is how long the app has for each button, otherwise 2.5: more while the PC is busy.
# TV_KEEPS_LOG=yes shows nothing of what goes to the log of the TV, as on one from a shop.
# For example: tool/build_webos.sh, then tool/device/webos_on_pc.sh apps/client/build/webos/*.ipk wait:10 shot:first back shot:asks
set -euo pipefail
source "$(dirname "$0")/../env.sh"
package=$(realpath "$1"); shift
folder=$root/.toolchain/webos_on_pc
data=$folder/data
# By its number: from another copy of the code somebody may make another one of this name meanwhile.
image=$(docker build --quiet -t everyfin-webos-on-pc "$root/tool/device/webos_on_pc")
[ -n "${KEEP:-}" ] || rm -rf "$data"
rm -rf "$folder/app" "$folder/out" "$data/log"
mkdir -p "$folder"/{app,out} "$data"
(cd "$folder/app" && ar x "$package" && tar -xzf data.tar.gz)
app=$(echo "$folder"/app/usr/palm/applications/*)
docker run --rm --user "$(id -u):$(id -g)" --memory "${BUILD_MEMORY:-6g}" --cpus "${BUILD_CPUS:-4}" --network "${NETWORK:-none}" \
  --tmpfs /run:mode=1777 -v "$folder/app:/app" -v "$data:/app/${app#"$folder/app/"}/appdata" -v "$folder/out:/out" \
  -v "$root/apps/client/test/stand_ins:/stand_ins:ro" \
  -e WAYLAND_DEBUG -e PATIENCE -e SWITCHES -e REAL_FILMS -e TV_KEEPS_LOG "$image" bash /code/run.sh "$@"
# A development build writes into a file of its own, as it does on a TV.
cat "$data"/log/* >>"$folder/out/app.log" 2>/dev/null || true
grep -aE "^(\[flutter[^]]*\] )?flutter: |^The (app|program) |\[bus\] .*not pretended" "$folder/out/app.log" || true
ls "$folder"/out/*.png 2>/dev/null || true
