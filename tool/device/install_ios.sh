#!/usr/bin/env bash
# Puts the app on an iPhone or iPad of one's own, from the Mac that it is plugged into or paired with. It is signed with
# the Apple Account in Xcode (Settings, Apple Accounts). A free one will do: then the app opens for seven days, and this
# has to run again after that. What the app keeps on the device stays.
#   install_ios.sh devices                     what Xcode knows, and which of it can be reached
#   install_ios.sh put <device> [package.ipa]  signs, installs and opens it. By itself it takes the one that
#                                              tool/build_ios.sh made last. <device> is a name, how one begins, or
#                                              what "devices" has in front of it
# By itself it only signs with the free team that belongs to a person alone, and never in the name of a company.
# TEAM=<ten letters> is for any other team.
# Run it in Terminal on that Mac. Over ssh the key to sign with is locked. macOS may ask whether codesign may use it.
# Apple then knows the device, and an app that is named after both the app and the team. If there was no certificate for
# this in the keychain, there is one now.
# The device wants its Developer Mode on (Settings, Privacy & Security), and once a yes for whoever signed it (Settings,
# General, VPN & Device Management).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=$root/.toolchain/install_ios

usage() {
  sed -n '2,/^set/s/^# \{0,1\}//p' "$0" >&2
  exit 2
}

fail() {
  echo "$1" >&2
  exit 1
}

# A line for each: whether it can be reached, its identifier, its name and what it is.
list_devices() {
  xcrun devicectl list devices --quiet --json-output "$work/devices.json" >/dev/null
  /usr/bin/python3 - "$work/devices.json" <<'PYTHON'
import json, sys

for device in json.load(open(sys.argv[1]))["result"]["devices"]:
    hardware, connection, about = (device[f"{part}Properties"] for part in ("hardware", "connection", "device"))
    if hardware.get("platform") != "iOS" or hardware.get("reality") == "simulated":
        continue
    is_reached = connection.get("pairingState") == "paired" and connection.get("tunnelState") != "unavailable"
    what = f"{hardware.get('marketingName', 'iOS')}, {about.get('osVersionNumber', '?')}"
    if about.get("developerModeStatus") == "disabled":
        what += ", Developer Mode is off"
    print("reached" if is_reached else "away", hardware["udid"], about.get("name", "?"), what, sep="\t")
PYTHON
  rm "$work/devices.json"
}

# Xcode writes the teams of its accounts down among its settings.
find_team() {
  local teams own
  teams=$(defaults export com.apple.dt.Xcode - | /usr/bin/python3 -c '
import plistlib, sys

def find(value):
    if isinstance(value, dict):
        if "teamID" in value:
            is_free = value.get("isFreeProvisioningTeam", value.get("teamType") == "Personal Team")
            yield value["teamID"], "own" if is_free else "other", value.get("teamName", "")
        value = list(value.values())
    if isinstance(value, list):
        for each in value:
            yield from find(each)

settings = plistlib.loads(sys.stdin.buffer.read())
for team in sorted(set(find([value for key, value in settings.items() if key.startswith("IDEProvisioningTeam")]))):
    print(*team, sep="\t")
')
  [[ -n $teams ]] || fail "Xcode has no Apple Account yet. Add one in its settings, at Apple Accounts"
  own=$(awk -F '\t' '$2 == "own"' <<<"$teams")
  [[ -n $own ]] || fail "None of these is the free team of a person. If it shall be one of them, say which with TEAM=:"$'\n'"$teams"
  (($(wc -l <<<"$own") == 1)) || fail "There is more than one team. Say which with TEAM=:"$'\n'"$own"
  cut -f 1 <<<"$own"
}

# Signs the app with everything that Xcode gave the empty one: its name, its certificate, its profile and its rights.
sign() {
  local app=$1 signer=$2 name identity part
  (cd "$work" && codesign -d --extract-certificates=certificate "$signer")
  identity=$(shasum "$work/certificate0" | cut -d ' ' -f 1)
  codesign -d --entitlements "$work/rights.plist" --xml "$signer"
  cp "$signer/embedded.mobileprovision" "$app/"
  name=$(plutil -extract CFBundleIdentifier raw "$signer/Info.plist")
  plutil -replace CFBundleIdentifier -string "$name" "$app/Info.plist"
  # From the inside out: each signature counts what lies in it.
  while IFS= read -r part; do
    codesign --force --timestamp=none --sign "$identity" "$part"
  done < <(find "$app/Frameworks" -depth \( -name '*.framework' -o -name '*.dylib' \))
  codesign --force --timestamp=none --sign "$identity" --entitlements "$work/rights.plist" "$app"
  codesign --verify --deep --strict "$app"
}

put() {
  local wanted=$1 package=$2 found reached udid name what team app identifier
  [[ -f $package ]] || fail "There is no package. tool/build_ios.sh makes one"
  found=$(list_devices | awk -F '\t' -v wanted="$wanted" '$2 == wanted || index(tolower($3), tolower(wanted)) == 1')
  [[ -n $found ]] || fail "Xcode knows no such device. Plug it in, and say there that this Mac is trusted"
  (($(wc -l <<<"$found") == 1)) || fail "Which of these?"$'\n'"$found"
  IFS=$'\t' read -r reached udid name what <<<"$found"
  [[ $reached == reached ]] || fail "$name cannot be reached. Wake it, or plug it in"
  team=${TEAM:-$(find_team)}
  rm -rf "$work/Payload"
  unzip -q "$package" -d "$work"
  app=$(echo "$work"/Payload/*.app)
  # A name belongs to the first team that asks Apple for it. With the team in it, nobody takes it from anybody else.
  identifier=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist").$team

  echo "Asking Apple for what it takes to sign for $name ($what)"
  # As if somebody pressed Run for an app of that name, which has nothing in it.
  xcodebuild build -quiet -project "$here/ios_signer/Signer.xcodeproj" -scheme Signer -destination "id=$udid" \
    -derivedDataPath "$work/signer" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    DEVELOPMENT_TEAM="$team" PRODUCT_BUNDLE_IDENTIFIER="$identifier"
  sign "$app" "$work/signer/Build/Products/Debug-iphoneos/Signer.app"
  echo "Installing"
  xcrun devicectl device install app --quiet --device "$udid" "$app"
  echo "It opens until $(security cms -D -i "$app/embedded.mobileprovision" | plutil -extract ExpirationDate raw -)"
  xcrun devicectl device process launch --quiet --terminate-existing --device "$udid" "$identifier" ||
    fail "It is there, but did not open. Unlock the device and open it there. Only if it then says that the developer is not"\
" trusted: Settings, General, VPN & Device Management, trust the account"
}

mkdir -p "$work"
case ${1:-} in
  devices) list_devices ;;
  put)
    (($# >= 2)) || usage
    put "$2" "${3:-$(echo "$root"/apps/client/build/ios/*.ipa)}"
    ;;
  *) usage ;;
esac
