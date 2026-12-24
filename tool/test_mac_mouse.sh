#!/usr/bin/env bash
# Clicks in the app that tool/build_macos.sh built, and checks that Flutter hears of it. The app gets a home of its own,
# and its window stays behind the others.
set -euo pipefail
source "$(dirname "$0")/env.sh"
apps=("$root"/apps/client/build/macos/*.app)
own=$(mktemp -d)
trap 'rm -rf "$own"' EXIT
clang -fobjc-arc -dynamiclib -framework Cocoa -o "$own/hand.dylib" "$root/tool/device/mac_hand.m"
open -g -n -W --stdout "$own/said" --env HOME="$own" --env CFFIXED_USER_HOME="$own" \
  --env DYLD_INSERT_LIBRARIES="$own/hand.dylib" "${apps[0]}"
cat "$own/said"
grep -qx "Clicks arrive" "$own/said"
