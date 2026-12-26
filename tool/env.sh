# Sourced by the other scripts. Everything downloaded lives in .toolchain, outside git.
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# Samsung's Flutter follows the official one by weeks and skips some of its fixes. So the TV app has a version of its own.
flutter_tizen_version=3.50.1-tizen.1.0.1
flutter_tizen_commit=59570348ff13a4ecf664cc63f160fb561a03fef1
flutter_version=3.50.4
flutter_commit=fd84ba6db81a704a5cc59ea539c3ecc244c930b3
# LG's Flutter is older still. Its compiler comes from LG's NDK: 11.4 for webOS 26, 12.0 for webOS 27.
webos_ndk_version=${WEBOS_NDK_VERSION:-11.4.0}
flutter_webos_version=3.47.9
flutter_webos_commit=01bbcb349cbb89d3e11c03c57c3c301bc8bbb261
flutter_webos_flutter_commit=c197ca5199e9ee5661e865596c9c07294dfab51c
if [ "$webos_ndk_version" = 11.2.0 ]; then
  # The first one for webOS 26. LG has an engine for it only in this Flutter, see tool/toolchain/webos_older_flutter.sh.
  flutter_webos_version=3.38.10
  flutter_webos_commit=950398131830e9bd5dc91e588c3db8f5c42322be
  flutter_webos_flutter_commit=c6f67dede3d4aa1aa7a69dd56a3494a5cde6cc80
fi
FLUTTER_TIZEN_ROOT=${FLUTTER_TIZEN_ROOT:-$root/.toolchain/flutter-tizen}
FLUTTER_WEBOS_ROOT=${FLUTTER_WEBOS_ROOT:-$root/.toolchain/flutter-webos}
OLDER_FLUTTER_WEBOS_ROOT=${OLDER_FLUTTER_WEBOS_ROOT:-$root/.toolchain/flutter-webos-older}
[ "$webos_ndk_version" != 11.2.0 ] || FLUTTER_WEBOS_ROOT=$OLDER_FLUTTER_WEBOS_ROOT
WEBOS_NDK_ROOT=${WEBOS_NDK_ROOT:-$root/.toolchain/webos-ndk}
# Not FLUTTER_ROOT, which every Flutter takes for the folder it lies in itself.
OFFICIAL_FLUTTER_ROOT=${OFFICIAL_FLUTTER_ROOT:-$root/.toolchain/flutter}
export PUB_CACHE=${PUB_CACHE:-$root/.toolchain/pub-cache} FLUTTER_SUPPRESS_ANALYTICS=true
dart=$FLUTTER_TIZEN_ROOT/flutter/bin/cache/dart-sdk/bin/dart
flutter_tizen=$FLUTTER_TIZEN_ROOT/bin/flutter-tizen
flutter=$OFFICIAL_FLUTTER_ROOT/bin/flutter
flutter_webos=$FLUTTER_WEBOS_ROOT/bin/flutter-webos
tizen_image=${TIZEN_IMAGE:-tizen-build}
linux_image=${LINUX_IMAGE:-everyfin-linux-build}
player_image=${PLAYER_IMAGE:-everyfin-linux-build-player}
windows_player_image=${WINDOWS_PLAYER_IMAGE:-everyfin-windows-build-player}
android_image=${ANDROID_IMAGE:-everyfin-android-build}
webos_image=${WEBOS_IMAGE:-everyfin-webos-build}

# Brings the code of the app, as it is right now, into a folder of its own. Every Flutter leaves notes beside the code
# about the packages it found, and two of them in one place take each other's.
copy_code() {
  mkdir -p "$1"
  rsync -a --delete --exclude-from="$root/.gitignore" "$root"/{apps,packages,third_party,docs} "$1/"
}
