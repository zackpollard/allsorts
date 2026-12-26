#!/bin/bash
# In the container: shows the app that lies in /app and does the steps, see tool/device/webos_on_pc.sh.
set -uo pipefail
declare -A codes=([back]=412 [ok]=28 [up]=103 [down]=108 [left]=105 [right]=106 [red]=398 [green]=399 [yellow]=400
  [blue]=401 [channelup]=402 [channeldown]=403 [guide]=362 [play]=207 [pause]=119 [stop]=128 [rewind]=168 [forward]=208
  [exit]=174 [home]=773 [1]=2 [2]=3 [3]=4 [4]=5 [5]=6 [6]=7 [7]=8 [8]=9 [9]=10 [0]=11)
# How long the app has for each button. Everything is drawn without a graphics chip, and by a pretended processor.
PATIENCE=${PATIENCE:-2.5}
export XDG_RUNTIME_DIR=/run/tv-user WAYLAND_DISPLAY=tv
mkdir -m 700 -p "$XDG_RUNTIME_DIR" && mkfifo /run/tv /run/luna

weston --backend=headless --renderer=pixman --width=1920 --height=1080 --shell=kiosk --modules=/tv/tv.so --socket=tv \
  --debug --idle-time=0 >/out/tv.log 2>&1 &
until [ -S "$XDG_RUNTIME_DIR/tv" ]; do sleep 0.1; done

# The app fetches and opens films as on a TV, and nobody sees them.
source=ndl_media.cc
if [[ ${REAL_FILMS:-} == yes ]]; then
  source=ndl_mpv.cc
  export MPV_LIBRARY=/usr/lib/arm-linux-gnueabi/libmpv.so.2
fi
export STAND_IN=/run/film
touch "$STAND_IN"
mkdir -p /out/lib
arm-linux-gnueabi-g++ -std=c++17 -O1 -fPIC -shared -Wl,-soname,libNDL_media.so.1 -I/stand_ins "/stand_ins/$source" \
  -o /out/lib/libNDL_media.so.1

cd /app/usr/palm/applications/*
id=$(sed -nE 's/.*"id": *"([^"]+)".*/\1/p' appinfo.json)
start() {
  local program
  program=$(sed -nE 's/.*"main": *"([^"]+)".*/\1/p' appinfo.json)
  LD_LIBRARY_PATH=$PWD/lib:/tv:/out/lib LIBGL_ALWAYS_SOFTWARE=1 qemu-arm-static "./$program" ${SWITCHES:+"{\"engine-switches\":$SWITCHES}"} 2>&1
  echo "The app ended with $?"
}
start >>/out/app.log &

tell() { timeout 5 bash -c 'echo "$2" >"$1"' - "$1" "$2" || echo "Nobody took: $2"; }
event() { tell /run/luna "getAppLifeEvents {\"returnValue\":true,\"appId\":\"$id\",\"event\":\"$1\"}"; }
press() {
  local code=${codes[$1]:-$1}
  tell /run/tv "key $code"
  sleep "$PATIENCE"
}
for step in "$@"; do
  value=${step#*:}
  case $step in
  wait:*) sleep "$value" ;;
  shot:*)
    (cd "$XDG_RUNTIME_DIR" && rm -f wayland-screenshot* && weston-screenshooter 2>/dev/null && mv wayland-screenshot* "/out/$value.png") ;;
  hide) tell /run/tv "state 1" && event background ;;
  show) tell /run/tv "state 3" && event foreground ;;
  film:*) echo "$value" >"$STAND_IN" ;;
  again) tell /run/luna 'registerNativeApp {"returnValue":true,"event":"relaunch","message":"relaunch","parameters":{}}' ;;
  bus:*) tell /run/luna "$value" ;;
  start) start >>/out/app.log & ;;
  move:* | type:* | wheel:* | click | close | focus:* | state:*) tell /run/tv "${step/:/ }" && sleep "$PATIENCE" ;;
  *) press "$step" ;;
  esac
done
