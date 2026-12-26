#!/usr/bin/env bash
# Runs the package for an LG TV on this PC, without a TV and without a window: tool/device/webos_on_pc.sh <package> <step>...
# It shows what the app and LG's engine do, not what a TV does: the TV around them is pretended, and nothing plays.
# What was written down and the pictures land in .toolchain/webos_on_pc. Steps:
#   back ok up down left right red green yellow blue channelup channeldown guide play pause stop rewind forward 0 to 9
#                     a button of the remote. Any other number is the code of one
#   move:"<x> <y>", click, wheel:<steps>    the pointer of the remote
#   type:<text>       from the keyboard on the screen, once a text field has asked for it
#   hide, show        another app in front, and back
#   again             the app is started while it runs
#   close, start      the TV closes the app, somebody starts it again
#   bus:"<method> <json>"   an answer of the TV to what the app asked on its bus
#   wait:<seconds>, shot:<name>             it takes about 8 seconds until the first page is there
# What the services of the TV answer is in tool/device/webos_on_pc/answers.txt. ANSWERS=<file> takes another one, for another TV.
# NETWORK=<network of docker> lets the app reach a test server. Otherwise it has none. KEEP=yes goes on with the data of the
# last time. SWITCHES='{"enable-impeller":true}' starts the engine with these. WAYLAND_DEBUG=1 writes down all that the app and
# the window system say. PATIENCE=<seconds> is how long the app has for each button, otherwise 2.5: more while the PC is busy.
# For example: tool/build_webos.sh, then tool/device/webos_on_pc.sh apps/client/build/webos/*.ipk wait:10 shot:first back shot:asks
set -euo pipefail
source "$(dirname "$0")/../env.sh"
package=$(realpath "$1"); shift
folder=$root/.toolchain/webos_on_pc
data=$folder/data
docker build --quiet -t everyfin-webos-on-pc "$root/tool/device/webos_on_pc" >/dev/null
[ -n "${KEEP:-}" ] || rm -rf "$data"
rm -rf "$folder/app" "$folder/out" "$data/log"
mkdir -p "$folder"/{app,out} "$data"
(cd "$folder/app" && ar x "$package" && tar -xzf data.tar.gz)
app=$(echo "$folder"/app/usr/palm/applications/*)
docker run --rm --user "$(id -u):$(id -g)" --memory "${BUILD_MEMORY:-6g}" --cpus "${BUILD_CPUS:-4}" --network "${NETWORK:-none}" \
  --tmpfs /run:mode=1777 -v "$folder/app:/app" -v "$data:/app/${app#"$folder/app/"}/appdata" -v "$folder/out:/out" \
  -e WAYLAND_DEBUG -e PATIENCE -e SWITCHES everyfin-webos-on-pc bash /code/run.sh "$@"
# A development build writes into a file of its own, as it does on a TV.
cat "$data"/log/* >>"$folder/out/app.log" 2>/dev/null || true
grep -aE "^\[flutter[^]]*\] flutter: |^The (app|program) |\[bus\] .*not pretended" "$folder/out/app.log" || true
ls "$folder"/out/*.png 2>/dev/null || true
