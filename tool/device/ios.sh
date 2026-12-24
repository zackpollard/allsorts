#!/usr/bin/env bash
# Does things to a simulated iPhone or iPad on a Mac with Xcode, without a window of it on that Mac and without a sound.
#   ios.sh iphone boot             starts it, and makes it first where there is none. "ipad" is the other one
#   ios.sh iphone install          the build for development: DEV_BRIDGE=... tool/build_ios.sh simulator
#   ios.sh iphone start            starts the app anew
#   ios.sh iphone stop
#   ios.sh iphone remove           takes the app off, with everything it keeps there
#   ios.sh iphone shot <file.png>  what is on its screen
#   ios.sh iphone log [minutes]    what the app and Flutter wrote down in the last ones, 5 at first
#   ios.sh iphone low-memory       tells all apps that there is too little
#   ios.sh iphone shutdown         when all is done: it takes much of the Mac's memory
#   ios.sh iphone simctl <words>   anything else, with DEVICE for the device
# MAC and MAC_FOLDER are the same as for tool/build_ios.sh. The devices are made in that folder too, apart from those of
# whoever uses the Mac. APP_SUFFIX=rig does it to the app that was built with that.
set -euo pipefail

usage() {
  sed -n '2,/^set/s/^# \{0,1\}//p' "$0" >&2
  exit 2
}

(($# >= 2)) || usage
case $1 in
  iphone) kind='iPhone 17 Pro' ;;
  ipad) kind='iPad Pro 11-inch (M5)' ;;
  *) usage ;;
esac
what=$2
shift 2
suffix=${APP_SUFFIX:-dev}
app=io.github.zackpollard.allsorts.$suffix
if [[ -n ${MAC:-} ]]; then
  folder=${MAC_FOLDER:-allsorts-build} code=ios
else
  folder=$(cd "$(dirname "$0")/../.." && pwd)/.toolchain code=..
fi

# On the Mac, in its folder.
there() {
  if [[ -n ${MAC:-} ]]; then
    # shellcheck disable=SC2029
    ssh "$MAC" "cd $(printf %q "$folder") && $(printf '%q ' "$@")" </dev/null
  else
    (cd "$folder" && "$@")
  fi
}
simctl() { there xcrun simctl --set simulators "$@"; }

there mkdir -p simulators
device=$(simctl list devices | awk -v kind="    $kind (" 'index($0, kind) == 1 { print substr($0, length(kind) + 1, 36); exit }')
if [[ $what == boot && -z $device ]]; then
  device=$(simctl create "$kind" "$kind")
  # Its keyboard would be heard from the loudspeakers of the Mac, and so would the lock.
  sounds=simulators/$device/data/Library/Preferences/com.apple.preferences.sounds.plist
  there mkdir -p "$(dirname "$sounds")"
  there plutil -create binary1 "$sounds"
  there plutil -insert keyboard-audio -integer 0 "$sounds"
  there plutil -insert lock-audio -integer 0 "$sounds"
fi
[[ -n $device ]] || { echo "There is no $kind yet. Begin with boot" >&2; exit 1; }

case $what in
  boot) simctl bootstatus "$device" -b ;;
  install) simctl install "$device" "$code/apps/client/build/ios/simulator/Allsorts ($suffix).app" ;;
  start) simctl launch --terminate-running-process "$device" "$app" ;;
  stop) simctl terminate "$device" "$app" ;;
  remove) simctl uninstall "$device" "$app" ;;
  shot)
    simctl io "$device" screenshot --type=png simulators/shot.png 2>/dev/null
    there cat simulators/shot.png >"${1:?The file for the picture}"
    ;;
  log) simctl spawn "$device" log show --style compact --last "${1:-5}m" --predicate 'processImagePath CONTAINS "Allsorts"' ;;
  low-memory) simctl spawn "$device" notifyutil -p UISimulatedMemoryWarningNotification ;;
  shutdown) simctl shutdown "$device" ;;
  simctl) simctl "${@//DEVICE/$device}" ;;
  *) usage ;;
esac
