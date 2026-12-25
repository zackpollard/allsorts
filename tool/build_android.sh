#!/usr/bin/env bash
# Builds the app for Android TV, in a container. Extra arguments go to the build.
# One file for devices with 32 and with 64 bits, because hardly anybody knows which of them their TV is. It is twice as large
# as one of them alone would be. TARGETS=android-x64 builds for the emulator on a PC instead.
# DEV_BRIDGE=http://<pc>:8787 builds the development version: a separate app beside the real one, with settings of its own,
# that reports to tool/device/bridge.py. APP_SUFFIX=rig names another one, and does so without the bridge as well.
# ANDROID_KEYS is a folder outside of this repository with the key that every version has to be signed with, or else nobody
# can install the next one over it. In it is key.properties, with storeFile (its name in that folder), storePassword, keyAlias
# and keyPassword. Without it the file is signed with a key that is made here and is good for trying only.
# CAR_SCREEN=yes makes a file for people who install it by hand: Android Auto has the pages of the app on the screen of a car as
# well then, while that is parked. It says that it is a game, so it is nothing for everybody, and offers no new versions. See docs/car.md.
# CHECKSUMS=new writes down anew what Gradle may fetch, with checksums. That is needed once another version of Flutter, Gradle
# or a plugin is used, and has to be looked through and committed.
set -euo pipefail
source "$(dirname "$0")/env.sh"
suffix=${APP_SUFFIX:-}
if [[ -n ${DEV_BRIDGE:-} ]]; then
  suffix=${suffix:-dev}
  set -- "--dart-define=DEV_BRIDGE=$DEV_BRIDGE" "$@"
fi
copy=$root/.toolchain/android
home=$root/.toolchain/android-home
mkdir -p "$home"
copy_code "$copy"
keys=()
if [[ -n ${ANDROID_KEYS:-} ]]; then
  keys=(-v "$(realpath "$ANDROID_KEYS"):/keys:ro" -e ANDROID_KEYS=/keys)
fi
# What Gradle fetches, and the key for trying, stay for the next time.
docker run --rm --user "$(id -u):$(id -g)" \
  -v "$copy:/everyfin" -v "$OFFICIAL_FLUTTER_ROOT:$OFFICIAL_FLUTTER_ROOT" -v "$PUB_CACHE:$PUB_CACHE" -v "$home:/home/builder" \
  -e HOME=/home/builder -e GRADLE_USER_HOME=/home/builder/gradle -e ANDROID_USER_HOME=/home/builder/android \
  -e PUB_CACHE="$PUB_CACHE" -e FLUTTER_SUPPRESS_ANALYTICS=true -e APP_SUFFIX="$suffix" -e GRADLE_OPTS -e CHECKSUMS -e CAR_SCREEN \
  "${keys[@]}" -w /everyfin/apps/client "$android_image" bash -euc '
    flutter=$1; shift
    "$flutter" pub get --enforce-lockfile
    gradle() {
      (cd android && ./gradlew "$@" -Ptarget=lib/main_android.dart -Pflutter.androidSdkRoot="$ANDROID_HOME" \
        -Pflutter.installedNdkVersions="$(ls "$ANDROID_HOME/ndk")")
    }
    if [[ ${CHECKSUMS:-} == new ]]; then
      # Gradle leaves out some of what it has fetched before.
      rm -rf android/gradle/verification-metadata.xml "$GRADLE_USER_HOME/caches"
      "$flutter" "$@" --config-only
      gradle --write-verification-metadata sha256 assembleRelease testReleaseUnitTest \
        -Ptarget-platform=android-arm,android-arm64,android-x64
    fi
    "$flutter" "$@"
    # The tests of what is written in Kotlin. Those in Dart need no Android, see tool/check.sh.
    gradle testReleaseUnitTest --quiet' build "$flutter" build apk --no-pub --release --target lib/main_android.dart \
  --target-platform "${TARGETS:-android-arm,android-arm64}" "$@"
if [[ ${CHECKSUMS:-} == new ]]; then
  cp "$copy/apps/client/android/gradle/verification-metadata.xml" "$root/apps/client/android/gradle/"
fi
name=everyfin${suffix:+-$suffix}
if [[ ${CAR_SCREEN:-} == yes ]]; then
  name+=-car
fi
package=$root/apps/client/build/android/$name.apk
mkdir -p "$(dirname "$package")"
cp "$copy/apps/client/build/app/outputs/flutter-apk/app-release.apk" "$package"
ls -l "$package"
