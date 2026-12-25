#!/usr/bin/env bash
# Runs inside the container and packs the app for Linux into one file: appimage.sh <bundle> <version> <file>
# An AppImage is a program that opens a file system lying behind itself, and starts what it finds there.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
bundle=$1 version=$2 file=$3
work=$(mktemp -d)
read -r name _ sum address < <(grep -v '^#' "$here/appimage.txt")
curl -fsSL --retry 3 -o "$work/runtime" "$address"
echo "$sum  $work/runtime" | sha256sum --check --quiet

app=$work/app
mkdir "$app"
cp -r "$bundle" "$app/usr"
cp "$here/../../apps/client/linux/AppRun" "$app/"
grep -v '^#' "$here/appimage.txt" >>"$app/usr/share/licences/sources.txt"
cp "$here/appimage_licences.txt" "$app/usr/share/licences/$name.txt"
# What puts AppImages into the menu of a desktop looks for these three at the top.
entry=$(basename "$app"/usr/share/applications/*.desktop)
{ cat "$app/usr/share/applications/$entry"; echo "X-AppImage-Version=$version"; } >"$app/$entry"
desktop-file-validate "$app/$entry"
icon=${entry%.desktop}.svg
cp "$app/usr/share/icons/hicolor/scalable/apps/$icon" "$app/"
cp "$app/$icon" "$app/.DirIcon"

# The same app always makes the same file, whoever builds it and when.
chmod -R u=rwX,go=rX "$app"
mksquashfs "$app" "$work/image" -quiet -no-progress -all-root -mkfs-time 0 -all-time 0 -comp zstd -Xcompression-level 19
cat "$work/runtime" "$work/image" >"$file"
chmod 755 "$file"
