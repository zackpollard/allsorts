# Sourced by the other scripts. Everything downloaded lives in .toolchain, outside git.
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# Samsung's Flutter follows the official one by weeks and skips some of its fixes. So the TV app has a version of its own.
flutter_tizen_version=3.50.1-tizen.1.0.1
flutter_tizen_commit=59570348ff13a4ecf664cc63f160fb561a03fef1
flutter_version=3.50.4
flutter_commit=fd84ba6db81a704a5cc59ea539c3ecc244c930b3
FLUTTER_TIZEN_ROOT=${FLUTTER_TIZEN_ROOT:-$root/.toolchain/flutter-tizen}
# Not FLUTTER_ROOT, which every Flutter takes for the folder it lies in itself.
OFFICIAL_FLUTTER_ROOT=${OFFICIAL_FLUTTER_ROOT:-$root/.toolchain/flutter}
export PUB_CACHE=${PUB_CACHE:-$root/.toolchain/pub-cache} FLUTTER_SUPPRESS_ANALYTICS=true
dart=$FLUTTER_TIZEN_ROOT/flutter/bin/cache/dart-sdk/bin/dart
flutter_tizen=$FLUTTER_TIZEN_ROOT/bin/flutter-tizen
flutter=$OFFICIAL_FLUTTER_ROOT/bin/flutter
tizen_image=${TIZEN_IMAGE:-tizen-build}
linux_image=${LINUX_IMAGE:-allsorts-linux-build}
player_image=${PLAYER_IMAGE:-allsorts-linux-build-player}
windows_player_image=${WINDOWS_PLAYER_IMAGE:-allsorts-windows-build-player}
android_image=${ANDROID_IMAGE:-allsorts-android-build}

# Brings the code of the app, as it is right now, into a folder of its own. Every Flutter leaves notes beside the code
# about the packages it found, and two of them in one place take each other's.
copy_code() {
  mkdir -p "$1"
  rsync -a --delete --exclude-from="$root/.gitignore" "$root"/{apps,packages,third_party,docs} "$1/"
}
