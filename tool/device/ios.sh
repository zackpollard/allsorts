#!/usr/bin/env bash
# Does things to a simulated iPhone or iPad on a Mac with Xcode, without a window of it on that Mac and without a sound.
#   ios.sh iphone boot             starts it, and makes it first where there is none. "ipad" is the other one
#   ios.sh iphone install          the build for development: DEV_BRIDGE=... tool/build_ios.sh simulator
#   ios.sh iphone start [words]    starts the app anew. With -apart it has a place of its own, as if it was just installed
#   ios.sh iphone stop
#   ios.sh iphone remove           takes the app off, with everything it keeps there
#   ios.sh iphone shot <file.png>  what is on its screen
#   ios.sh iphone log [minutes]    what the app and Flutter wrote down in the last ones, 5 at first
#   ios.sh iphone low-memory       tells all apps that there is too little
#   ios.sh iphone hand <words>     fingers and keys, in points of the screen, on the app that was built last:
#     read                                                                             what is there, and where
#     tap 100 200 | tap <what it says there> | double-tap 100 200 | hold 100 200 [seconds]
#     drag 100 700 100 200 | throw 100 700 100 200
#     point 100 200 | click 100 200 | other-click 100 200 | scroll 100 200 0 300 (goes on down)  a mouse, a trackpad
#     type <words> | key up|return|escape|f|... [cmd] [shift] [alt] [ctrl]              a keyboard
#     outside <any of these>                                                           on what iOS itself shows, in front of all apps
#     turn upright|left|right|over | home | back | lock                                the device itself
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
app=org.everyfin.$suffix
if [[ -n ${MAC:-} ]]; then
  folder=${MAC_FOLDER:-everyfin-build} code=ios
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

# On the Mac: orders for ios_hands, which is built when it is not yet, and woken when iOS has put it to sleep. That
# happens as soon as nobody asked it for anything for half a minute.
hand=$(
  cat <<'THERE'
set -euo pipefail
code=$1/tool/device/ios_hands device=$2 app=$3
shift 3
hands=org.everyfin.hands.xctrunner
runner=simulators/hands/Build/Products/Debug-iphonesimulator/Hands-Runner.app
work=$PWD/simulators/hands/$device

ask() {
  rm -f "$work/answer"
  printf '%s' "$(printf '%s\n' "$@")" >"$work/new"
  mv "$work/new" "$work/order"
  for _ in {1..40}; do
    [[ -e $work/order ]] || return 0
    sleep 0.05
  done
  return 1
}

wait_for() {
  for _ in {1..600}; do
    [[ ! -e $1 ]] || return 0
    sleep 0.1
  done
  echo "No answer"
  exit 1
}

if [[ ! -d $runner || -n $(find "$code" -type f -newer "$runner") ]]; then
  [[ ! -d home ]] || export HOME=$PWD/home CFFIXED_USER_HOME=$PWD/home TMPDIR=$PWD/tmp
  nice xcodebuild build-for-testing -quiet -project "$code/Hands.xcodeproj" -scheme Hands -sdk iphonesimulator \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath simulators/hands \
    CODE_SIGNING_ALLOWED=NO ARCHS="$(uname -m)" >simulators/hands.log 2>&1 || { cat simulators/hands.log >&2; exit 1; }
  touch "$runner"
  # The one from before would go on answering.
  xcrun simctl --set simulators terminate "$device" "$hands" 2>/dev/null || true
  rm -rf "$work"
fi
mkdir -p "$work"
if ! ask "$@"; then
  rm -f "$work"/{order,ready}
  developer=$(xcrun --sdk iphonesimulator --show-sdk-platform-path)/Developer
  export SIMCTL_CHILD_HANDS=$work SIMCTL_CHILD_APP=$app
  export SIMCTL_CHILD_DYLD_LIBRARY_PATH=$developer/usr/lib
  export SIMCTL_CHILD_DYLD_FRAMEWORK_PATH=$developer/Library/Frameworks:$developer/Library/PrivateFrameworks
  xcrun simctl --set simulators install "$device" "$runner"
  xcrun simctl --set simulators launch --terminate-running-process "$device" "$hands" >&2
  # They begin once they are out of sight, and on an iPad they do not get there by themselves.
  xcrun simctl --set simulators launch "$device" "$app" >&2
  wait_for "$work/ready"
  ask "$@"
fi
wait_for "$work/answer"
cat "$work/answer"
grep -qx "done" "$work/answer"
THERE
)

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
  install) simctl install "$device" "$code/apps/client/build/ios/simulator/Everyfin ($suffix).app" ;;
  start) simctl launch --terminate-running-process "$device" "$app" "$@" ;;
  stop) simctl terminate "$device" "$app" ;;
  remove) simctl uninstall "$device" "$app" ;;
  shot)
    simctl io "$device" screenshot --type=png simulators/shot.png 2>/dev/null
    there cat simulators/shot.png >"${1:?The file for the picture}"
    ;;
  log) simctl spawn "$device" log show --style compact --last "${1:-5}m" --predicate 'processImagePath CONTAINS "Everyfin"' ;;
  low-memory) there touch "$(simctl getenv "$device" SIMULATOR_MEMORY_WARNINGS)" ;;
  hand) there /bin/bash -c "$hand" hand "$code" "$device" "$app" "${@:?What the hand does}" ;;
  shutdown) simctl shutdown "$device" ;;
  simctl) simctl "${@//DEVICE/$device}" ;;
  *) usage ;;
esac
