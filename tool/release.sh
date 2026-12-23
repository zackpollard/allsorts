#!/usr/bin/env bash
# Builds the package that other people install, from what is on GitHub and nothing else: tool/release.sh [commit]
# The version is the one in the manifest. It lands in .toolchain/release/allsorts-<version>.tpk; publishing it is a step of its own.
set -euo pipefail
source "$(dirname "$0")/env.sh"
commit=${1:-origin/main}
folder=$root/.toolchain/release
export FLUTTER_TIZEN_ROOT TIZEN_IMAGE=$tizen_image
unset DEV_BRIDGE

rm -rf "$folder"
git clone --quiet --shared --no-checkout "$root" "$folder/code"
git -C "$folder/code" checkout --quiet --detach "$(git -C "$root" rev-parse "$commit")"
version=$(sed -nE 's/.*<manifest .* version="([^"]+)".*/\1/p' "$folder/code/apps/client/tizen/tizen-manifest.xml")
grep -q "^version: $version$" "$folder/code/apps/client/pubspec.yaml" || { echo "The manifest and pubspec.yaml have different versions"; exit 1; }

PLACE=/build/allsorts "$folder/code/tool/build_tizen.sh"
package=$folder/allsorts-$version.tpk
cp "$folder"/code/apps/client/build/tizen/tpk/*.tpk "$package"

# Nothing from the PC it was built on belongs in there.
mkdir "$folder/opened" && unzip -q "$package" -d "$folder/opened"
person=$(id -un)
wide=$(sed "s/./&\\\\x00/g" <<<"/$person/")
if grep -rlaE "/$person/|$root|$FLUTTER_TIZEN_ROOT|192\.168\.[0-9]+\.[0-9]+" "$folder/opened" || grep -rlaP "$wide" "$folder/opened"; then
  echo "The files above name this PC or its network"
  exit 1
fi
# The package has what it always had, and nothing that is meant for another device.
if ! diff "$folder/code/tool/toolchain/package.txt" <(cd "$folder/opened" && find . -type f -printf '%P\n' | LC_ALL=C sort); then
  echo "The files above are missing in the package (<) or new (>). tool/toolchain/package.txt says what belongs in there"
  exit 1
fi
sha256sum "$package"
