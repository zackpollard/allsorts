#!/usr/bin/env bash
# Runs inside the container. Signs with a throwaway certificate, because installing signs again.
set -euo pipefail
eval "$(dbus-launch --sh-syntax)"
printf 'x\n' | gnome-keyring-daemon --unlock --components=secrets >/dev/null 2>&1
password=$(head -c 12 /dev/urandom | base64 | tr -dc 'a-zA-Z0-9')
"$TIZEN_SDK/tools/ide/bin/tizen" certificate -a build -p "$password" -c GB -n build -f build -- "$HOME" >/dev/null
"$TIZEN_SDK/tools/ide/bin/tizen" security-profiles add -n build -a "$HOME/build.p12" -p "$password" >/dev/null
flutter-tizen build tpk --device-profile tv --security-profile build "$@"
