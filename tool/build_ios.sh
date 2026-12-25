#!/usr/bin/env bash
# Builds the app for iPhones and iPads, on a Mac with Xcode and its part for iOS, after tool/setup.sh ios there. It lands
# in apps/client/build/ios as everyfin-<version>.ipa, without a signature: whoever puts it on a device signs it. Extra
# arguments go to the build.
# MAC=name@address, as ssh knows it, has it built over there, set up as well, and brings it back. On that Mac everything
# stays in one folder: MAC_FOLDER, or else everyfin-build in the home of whoever signs in.
# "simulator" as the first argument builds for a simulated device instead, which is what tool/device/ios.sh installs.
# DEV_BRIDGE and APP_SUFFIX are the same as for tool/build_macos.sh. Such a build makes no sound and stops nobody else's.
set -euo pipefail
source "$(dirname "$0")/env.sh"
folder=$root/apps/client/build/ios

if [[ -n ${MAC:-} ]]; then
  there=${MAC_FOLDER:-everyfin-build}
  # shellcheck disable=SC2029
  ssh "$MAC" "mkdir -p $(printf %q "$there")/{ios,home,tmp}"
  rsync -a --delete --exclude-from="$root/.gitignore" "$root"/{apps,packages,third_party,docs,tool,.gitignore} "$MAC:$there/ios/"
  # Every tool writes into this folder only, and leaves the rest of the Mac to whoever uses it.
  ssh "$MAC" /bin/bash -s -- "$(printf '%q ' "$there" "${DEV_BRIDGE:-}" "${APP_SUFFIX:-}" "$@")" <<'THERE'
cd "$1" && there=$PWD
export HOME=$there/home CFFIXED_USER_HOME=$there/home TMPDIR=$there/tmp PUB_CACHE=$there/pub-cache OFFICIAL_FLUTTER_ROOT=$there/flutter
export DEV_BRIDGE=$2 APP_SUFFIX=$3
shift 3
nice ios/tool/setup.sh ios && nice ios/tool/build_ios.sh "$@"
THERE
  rm -rf "$folder"
  mkdir -p "$folder"
  rsync -a "$MAC:$there/ios/apps/client/build/ios/" "$folder/"
  exit
fi

target=(--release --no-codesign)
products=iphoneos
if [[ ${1:-} == simulator ]]; then
  shift
  target=(--debug --simulator --no-codesign)
  products=iphonesimulator
fi
name=Everyfin
if [[ -n ${DEV_BRIDGE:-} ]]; then
  suffix=${APP_SUFFIX:-dev}
  name="$name ($suffix)"
  # Flutter hands these on to Xcode.
  export FLUTTER_XCODE_PRODUCT_NAME=$name FLUTTER_XCODE_PRODUCT_BUNDLE_IDENTIFIER=io.github.zackpollard.everyfin.$suffix
  export FLUTTER_XCODE_SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEVELOPMENT
  set -- "--dart-define=DEV_BRIDGE=$DEV_BRIDGE" "$@"
fi
flutter=("$flutter" --no-version-check)
copy=$root/.toolchain/ios
copy_code "$copy"
built=$copy/apps/client/build/ios
rm -rf "${built:?}/$products"
(
  cd "$copy/apps/client"
  "${flutter[@]}" pub get --enforce-lockfile
  "${flutter[@]}" build ios --no-pub "${target[@]}" --target lib/main_ios.dart "$@"
)

# What only a build for development has, `Silence.swift` among it, and nobody else may get.
is_silent=no
! grep -qF client/development "$built/$products/$name.app/$name"* || is_silent=yes
if [[ $is_silent != "$([[ -n ${DEV_BRIDGE:-} ]] && echo yes || echo no)" ]]; then
  echo "This would be a build for everybody with parts for development in it, or one for development that can be heard"
  exit 1
fi

rm -rf "$folder"
mkdir -p "$folder"
if [[ $products == *simulator ]]; then
  ditto "$built/$products/$name.app" "$folder/simulator/$name.app"
  exit
fi

mkdir "$folder/Payload"
app=$folder/Payload/$name.app
ditto "$built/$products/$name.app" "$app"
if grep -rlF "$root" "$app"; then
  echo "The files above name the Mac that they were built on"
  exit 1
fi
# It has what it always had, and asks for nothing new. What it asks for and what it does out of sight count as well.
list_content() {
  (cd "$folder/Payload" && find . -type f | sed 's|^\./||')
  plutil -convert xml1 -o - "$app/Info.plist" | grep -oE 'NS[A-Za-z]+UsageDescription'
  echo "UIBackgroundModes $(plutil -extract UIBackgroundModes json -o - "$app/Info.plist")"
}
list=$root/tool/toolchain/package_ios.txt
if [[ -z ${DEV_BRIDGE:-} ]] && ! diff "$list" <(list_content | LC_ALL=C sort); then
  echo "What is above is missing in the package (<) or new (>). $list says what belongs in there"
  exit 1
fi
version=$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")
package=$folder/everyfin-$version.ipa
[[ -z ${DEV_BRIDGE:-} ]] || package=$folder/everyfin-$suffix.ipa
(cd "$folder" && zip -qry "$package" Payload)
rm -r "$folder/Payload"
du -h "$package"
