#!/usr/bin/env bash
# Does things to an Android device from this PC, and only to the one whose address comes first. Needs adb.
#   android.sh <address> connect              asks to be let in. Someone has to allow that on its screen, once
#   android.sh <address> install [package]    the build for development, or the package named
#   android.sh <address> start [texture] [old]  starts it anew, and says how many milliseconds that took. As a texture, Flutter
#                                             is drawn into the window. Old is how it drew before Impeller
#   android.sh <address> stop
#   android.sh <address> remove               takes it off the device, with everything it keeps there
#   android.sh <address> key down ok home     keys as from its remote: up down left right ok back home menu play pause
#                                             playpause stop next previous forward rewind channelup channeldown sleep wake 0-9
#   android.sh <address> shot <file.png>      what is on its screen, with the film, in colours of a screen without HDR
#   android.sh <address> log                  what the app and Flutter wrote down, and the last crash
#   android.sh <address> numbers <file>       writes one more line: memory, processor time since its start, and the pictures
#                                             that each layer has shown since the last time
#   android.sh <address> reverse <port>       lets the app reach this port of this PC at 127.0.0.1
#   android.sh <address> tap 540 1200         a finger, in pixels of the screen
#   android.sh <address> finger down 2 1200   one that stays there until it goes up: down, move and up. Between them the
#                                             system shows where Back would lead
#   android.sh <address> turn left            the device itself: up, left or right. "free" is as somebody holds it
#   android.sh <address> texts 130            how large the device wants all texts, in percent
#   android.sh <address> night on             or off
#   android.sh <address> buttons off          has the edges of the screen for Back instead of buttons, from Android 10 on
#   android.sh <address> shell <command>      anything else
#   android.sh emulator-5580 emulate <folder> [image]  starts a phone with 2 GB on this PC, and waits for it. The folder
#                                             keeps it for the next time. The image is one that the SDK in ANDROID_HOME
#                                             has, such as android-36/default
#   android.sh emulator-5580 end              switches that one off
# The address is the one of the device in its network settings, or what `adb devices` calls it.
# APP=io.github.zackpollard.everyfin does it to the real app instead of the one for development.
# tool/build_android.sh makes that one. measure_android.py uses this to try out a device by itself.
set -euo pipefail
here=$(dirname "$(realpath "$0")")

usage() {
  sed -n '2,/^set/s/^# \{0,1\}//p' "$0" >&2
  exit 2
}

(($# >= 2)) || usage
address=$1 what=$2
shift 2
[[ $address != *[!0-9.]* && $address == *.*.*.* ]] && address+=:5555
app=${APP:-io.github.zackpollard.everyfin.dev}

device() { adb -s "$address" "$@" </dev/null; }

declare -A keys=(
  [up]=DPAD_UP [down]=DPAD_DOWN [left]=DPAD_LEFT [right]=DPAD_RIGHT [ok]=DPAD_CENTER [back]=BACK [home]=HOME [menu]=MENU
  [play]=MEDIA_PLAY [pause]=MEDIA_PAUSE [playpause]=MEDIA_PLAY_PAUSE [stop]=MEDIA_STOP [next]=MEDIA_NEXT
  [previous]=MEDIA_PREVIOUS [forward]=MEDIA_FAST_FORWARD [rewind]=MEDIA_REWIND [channelup]=CHANNEL_UP
  [channeldown]=CHANNEL_DOWN [sleep]=SLEEP [wake]=WAKEUP
)

# A phone of a usual size, held upright.
emulate() {
  local folder image=${2:-android-36/default}
  folder=$(realpath -m "$1")
  [[ -d ${ANDROID_HOME:?The folder of the SDK}/system-images/$image/x86_64 ]] || { echo "The SDK has no $image" >&2 && exit 1; }
  if [[ ! -e $folder/phone.ini ]]; then
    mkdir -p "$folder/phone.avd"
    printf '%s\n' "path=$folder/phone.avd" "target=${image%/*}" >"$folder/phone.ini"
    printf '%s\n' abi.type=x86_64 hw.cpu.arch=x86_64 hw.cpu.ncore=4 hw.ramSize=2048 hw.gpu.enabled=yes \
      hw.lcd.width=1080 hw.lcd.height=2400 hw.lcd.density=420 hw.screen=multi-touch hw.mainKeys=no hw.keyboard=no \
      hw.camera.back=none hw.camera.front=none "tag.id=${image#*/}" "image.sysdir.1=system-images/$image/x86_64/" \
      >"$folder/phone.avd/config.ini"
  fi
  ANDROID_AVD_HOME=$folder setsid "$ANDROID_HOME/emulator/emulator" -avd phone -port "${address#emulator-}" -memory 2048 \
    -no-window -no-audio -no-boot-anim -no-snapshot -no-metrics >"$folder/log.txt" 2>&1 </dev/null &
  timeout 300 adb -s "$address" wait-for-device shell 'until [ "$(getprop sys.boot_completed)" = 1 ]; do sleep 1; done'
}

case $what in
  connect) adb connect "$address" </dev/null ;;
  install) device install -r "${1:-$here/../../apps/client/build/android/everyfin-dev.apk}" ;;
  start)
    how=()
    for word; do
      case $word in
        texture | old) how+=(--ez "$word" true) ;;
        *) usage ;;
      esac
    done
    device shell am force-stop "$app"
    device shell am start -W -n "$app/io.github.zackpollard.everyfin.MainActivity" "${how[@]}" | sed -n 's/^TotalTime: //p'
    ;;
  stop) device shell am force-stop "$app" ;;
  remove) device uninstall "$app" ;;
  key)
    for key; do
      [[ $key == [0-9] || -n ${keys[$key]:-} ]] || usage
      device shell input keyevent "KEYCODE_${keys[$key]:-$key}"
    done
    ;;
  shot) device exec-out screencap -p >"${1:?The file for the picture}" ;;
  log)
    device logcat -d -v time | grep -iE 'flutter|everyfin|media3|exoplayer' || true
    device logcat -d -v time -b crash
    ;;
  numbers) exec python3 "$here/measure_android.py" numbers "$address" "${1:?The file for the numbers}" ;;
  reverse) device reverse "tcp:$1" "tcp:$1" ;;
  shell) device shell "$@" ;;
  tap) device shell input tap "$1" "$2" ;;
  finger) device shell input motionevent "${1^^}" "$2" "$3" ;;
  turn)
    case ${1:-} in
      free) device shell settings put system accelerometer_rotation 1 ;;
      up | left | right)
        declare -A ways=([up]=0 [left]=1 [right]=3)
        device shell settings put system accelerometer_rotation 0
        device shell settings put system user_rotation "${ways[$1]}"
        ;;
      *) usage ;;
    esac
    ;;
  texts) device shell settings put system font_scale "$(python3 -c 'import sys; print(int(sys.argv[1]) / 100)' "$1")" ;;
  night)
    [[ ${1:-} == on || ${1:-} == off ]] || usage
    device shell cmd uimode night "$([[ $1 == on ]] && echo yes || echo no)"
    ;;
  buttons)
    [[ ${1:-} == on || ${1:-} == off ]] || usage
    device shell cmd overlay enable-exclusive --category \
      "com.android.internal.systemui.navbar.$([[ $1 == on ]] && echo threebutton || echo gestural)"
    ;;
  emulate) emulate "${1:?The folder for the phone}" "${2:-}" ;;
  end) device emu kill ;;
  *) usage ;;
esac
