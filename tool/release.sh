#!/usr/bin/env bash
# Builds the packages that other people install, from what is on GitHub and nothing else: tool/release.sh [commit]
# The version is the one in the manifest. They land in .toolchain/release: allsorts-<version>.tpk for Samsung TVs,
# allsorts-<version>-x86_64.AppImage for Linux, and with ANDROID_KEYS, which tool/build_android.sh explains,
# allsorts-<version>.apk for Android TV. newest.json beside them is what the app reads to find out about a new version, see
# tool/describe_release.py. Publishing is a step of its own: .github/workflows/release.yml.
set -euo pipefail
source "$(dirname "$0")/env.sh"
commit=${1:-origin/main}
folder=$root/.toolchain/release
export FLUTTER_TIZEN_ROOT OFFICIAL_FLUTTER_ROOT
export TIZEN_IMAGE=$tizen_image LINUX_IMAGE=$linux_image PLAYER_IMAGE=$player_image ANDROID_IMAGE=$android_image
unset DEV_BRIDGE

rm -rf "$folder"
git clone --quiet --shared --no-checkout "$root" "$folder/code"
git -C "$folder/code" checkout --quiet --detach "$(git -C "$root" rev-parse "$commit")"
version=$(sed -nE 's/.*<manifest .* version="([^"]+)".*/\1/p' "$folder/code/apps/client/tizen/tizen-manifest.xml")
grep -q "^version: $version$" "$folder/code/apps/client/pubspec.yaml" || { echo "The manifest and pubspec.yaml have different versions"; exit 1; }

PLACE=/build/allsorts "$folder/code/tool/build_tizen.sh"
package=$folder/allsorts-$version.tpk
cp "$folder"/code/apps/client/build/tizen/tpk/*.tpk "$package"

# Nothing from the PC it was built on belongs in there. Prints what is inside.
open_package() {
  local package=$1 opened=$folder/opened
  rm -rf "$opened"
  if [[ $package == *.AppImage ]]; then
    (cd "$folder" && "$package" --appimage-extract >/dev/null && mv squashfs-root "$opened")
  else
    mkdir "$opened" && unzip -q "$package" -d "$opened"
  fi
  local home wide
  # Their folder and not their name, because at GitHub that is "runner", as are parts of other people's code.
  home=$(getent passwd "$(id -u)" | cut -d: -f6)
  wide=$(sed "s/./&\\\\x00/g" <<<"$home/")
  if grep -rlaE "$home/|$root|$FLUTTER_TIZEN_ROOT|$OFFICIAL_FLUTTER_ROOT|192\.168\.[0-9]+\.[0-9]+" "$opened" >&2 || grep -rlaP "$wide" "$opened" >&2; then
    echo "The files above name this PC or its network" >&2
    return 1
  fi
  (cd "$opened" && find . -type f -printf '%P\n')
}

# The package has what it always had, and nothing that is meant for another device.
check_content() {
  local list=tool/toolchain/$1
  if ! diff "$folder/code/$list" <(LC_ALL=C sort <<<"$2"); then
    echo "What is above is missing in the package (<) or new (>). $list says what belongs in there"
    exit 1
  fi
}

content=$(open_package "$package")
check_content package.txt "$content"
sha256sum "$package"

"$folder/code/tool/build_linux.sh"
package=$folder/allsorts-$version-x86_64.AppImage
cp "$folder/code/apps/client/build/linux/$(basename "$package")" "$package"
content=$(open_package "$package")
check_content package_linux.txt "$content"
sha256sum "$package"

if [ -z "${ANDROID_KEYS:-}" ]; then
  echo "Nothing for Android TV, because ANDROID_KEYS is not set"
  "$folder/code/tool/describe_release.py" "$folder" "$version"
  exit
fi
"$folder/code/tool/build_android.sh"
package=$folder/allsorts-$version.apk
cp "$folder/code/apps/client/build/android/allsorts.apk" "$package"
# Android's tools choose the names in these two folders. Libraries bring permissions along, so those count as well.
content=$(open_package "$package" | grep -vE '^(META-INF|res)/')
permissions=$(docker run --rm -v "$package:/app.apk:ro" "$android_image" bash -c '"$ANDROID_HOME"/build-tools/*/aapt2 dump permissions /app.apk' |
  sed -nE "s/^uses-permission[^:]*: name='([^']+)'.*/\1/p")
check_content package_android.txt "$content"$'\n'"$permissions"
sha256sum "$package"
"$folder/code/tool/describe_release.py" "$folder" "$version"
