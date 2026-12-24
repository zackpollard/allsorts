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
#   android.sh <address> shell <command>      anything else
# The address is the one of the device in its network settings, or what `adb devices` calls it.
# APP=io.github.zackpollard.allsorts does it to the real app instead of the one for development.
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
app=${APP:-io.github.zackpollard.allsorts.dev}

device() { adb -s "$address" "$@" </dev/null; }

declare -A keys=(
  [up]=DPAD_UP [down]=DPAD_DOWN [left]=DPAD_LEFT [right]=DPAD_RIGHT [ok]=DPAD_CENTER [back]=BACK [home]=HOME [menu]=MENU
  [play]=MEDIA_PLAY [pause]=MEDIA_PAUSE [playpause]=MEDIA_PLAY_PAUSE [stop]=MEDIA_STOP [next]=MEDIA_NEXT
  [previous]=MEDIA_PREVIOUS [forward]=MEDIA_FAST_FORWARD [rewind]=MEDIA_REWIND [channelup]=CHANNEL_UP
  [channeldown]=CHANNEL_DOWN [sleep]=SLEEP [wake]=WAKEUP
)

case $what in
  connect) adb connect "$address" </dev/null ;;
  install) device install -r "${1:-$here/../../apps/client/build/android/allsorts-dev.apk}" ;;
  start)
    how=()
    for word; do
      case $word in
        texture | old) how+=(--ez "$word" true) ;;
        *) usage ;;
      esac
    done
    device shell am force-stop "$app"
    device shell am start -W -n "$app/io.github.zackpollard.allsorts.MainActivity" "${how[@]}" | sed -n 's/^TotalTime: //p'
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
    device logcat -d -v time | grep -iE 'flutter|allsorts|media3|exoplayer' || true
    device logcat -d -v time -b crash
    ;;
  numbers) exec python3 "$here/measure_android.py" numbers "$address" "${1:?The file for the numbers}" ;;
  reverse) device reverse "tcp:$1" "tcp:$1" ;;
  shell) device shell "$@" ;;
  *) usage ;;
esac
