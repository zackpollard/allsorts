# Sourced by the other scripts. Everything downloaded lives in .toolchain, outside git.
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
flutter_tizen_version=3.50.1-tizen.1.0.1
FLUTTER_TIZEN_ROOT=${FLUTTER_TIZEN_ROOT:-$root/.toolchain/flutter-tizen}
export PUB_CACHE=${PUB_CACHE:-$root/.toolchain/pub-cache} FLUTTER_SUPPRESS_ANALYTICS=true
dart=$FLUTTER_TIZEN_ROOT/flutter/bin/cache/dart-sdk/bin/dart
flutter=$FLUTTER_TIZEN_ROOT/bin/flutter-tizen
tizen_image=${TIZEN_IMAGE:-tizen-build}
