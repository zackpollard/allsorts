#!/usr/bin/env bash
# Everything that has to be green: format, analysis, tests, and generated code that matches its source.
# The TV app is built with another Flutter than the rest, so analysis and the client's tests run with both.
# tool/check.sh <name>... does only the parts of these names, such as test-core. With a - before the names it does all others.
set -uo pipefail
source "$(dirname "$0")/env.sh"
mkdir -p "$root/.toolchain"
logs=$(mktemp -d -p "$root/.toolchain")
trap 'rm -rf "$logs"' EXIT
declare -A jobs
skipped=
# On a machine with few processors they take turns. Some tests wait for real time, and fail where all of it is taken.
places=$((($(nproc) + 3) / 4))

only=" $* "
known=" "
is_wanted() {
  case $only in
    "  ") true ;;
    " -"*) [[ $only != *" -$1 "* ]] ;;
    *) [[ $only == *" $1 "* ]] ;;
  esac
}
run() {
  local name=$1; shift
  known+="$name "
  is_wanted "$name" || return 0
  while (($(jobs -rp | wc -l) >= places)); do sleep 0.1; done
  "$@" >"$logs/$name" 2>&1 &
  jobs[$name]=$!
}

# The packages as the lock files have them, from what is here already. tool/setup.sh fetches what is not.
get_packages() {
  local code=$1 dart=$2 flutter=$3
  for package in packages/jellyfin_api packages/core packages/cast; do
    (cd "$code/$package" && "$dart" pub get --offline --enforce-lockfile) || return 1
  done
  (cd "$code/apps/client" && "$flutter" pub get --offline --enforce-lockfile)
}

generated() {
  cd "$root/packages/jellyfin_api" && cp lib/src/*.g.dart "$logs/" && "$dart" run tool/generate.dart || return 1
  for file in lib/src/*.g.dart; do cmp "$file" "$logs/$(basename "$file")" || return 1; done
}

get_packages "$root" "$dart" "$flutter_tizen" >"$logs/packages.log" 2>&1 || { cat "$logs/packages.log"; echo "FAIL packages differ from the lock files, or are missing"; exit 1; }
generated >"$logs/generated.log" 2>&1 || { cat "$logs/generated.log"; echo "FAIL generated code was out of date"; exit 1; }
# The two longest come first, so that the others fill the time beside them.
run test-client bash -c "cd '$root/apps/client' && '$flutter_tizen' test --no-pub"
if [ -x "$flutter" ]; then
  copy=$root/.toolchain/check
  official_dart=$OFFICIAL_FLUTTER_ROOT/bin/cache/dart-sdk/bin/dart
  if copy_code "$copy" && get_packages "$copy" "$official_dart" "$flutter" >"$logs/copy.log" 2>&1; then
    # Far from Greenwich, where the other run may well be.
    run "test-client-$flutter_version" bash -c "cd '$copy/apps/client' && TZ=America/Los_Angeles '$flutter' test --no-pub"
    run "analyze-$flutter_version" "$official_dart" analyze "$copy/packages" "$copy/apps"
  else
    run "packages-$flutter_version" bash -c "cat '$logs/copy.log'; false"
  fi
else
  skipped="analysis and tests of the client with Flutter $flutter_version, which is not in $OFFICIAL_FLUTTER_ROOT. tool/setup.sh fetches it."
fi
# LG's Flutter is older than both and lacks some of what they have. Its compiler finds that, and so does its analysis.
webos_flutter=$FLUTTER_WEBOS_ROOT/flutter/bin/flutter
if [ -x "$webos_flutter" ]; then
  webos_copy=$root/.toolchain/check-webos
  webos_dart=$FLUTTER_WEBOS_ROOT/flutter/bin/cache/dart-sdk/bin/dart
  if copy_code "$webos_copy" && cp "$root/apps/client/webos/pubspec.lock" "$webos_copy/apps/client/" &&
    get_packages "$webos_copy" "$webos_dart" "$webos_flutter" >"$logs/copy-webos.log" 2>&1; then
    run analyze-webos "$webos_dart" analyze "$webos_copy/packages" "$webos_copy/apps/client/lib"
  else
    run packages-webos bash -c "cat '$logs/copy-webos.log'; false"
  fi
else
  skipped="${skipped:+$skipped
SKIP }analysis with the Flutter of LG TVs, which is not in $FLUTTER_WEBOS_ROOT. tool/setup.sh webos fetches it."
fi
# The one for the first TVs with webOS 26 is too old for what the packages are tested with, and only builds the client.
older_flutter=$OLDER_FLUTTER_WEBOS_ROOT/flutter/bin/flutter
if [ -x "$older_flutter" ]; then
  older_copy=$root/.toolchain/check-webos-older
  copy_code "$older_copy" && "$root/tool/toolchain/webos_older_flutter.sh" "$older_copy/apps/client" &&
    run analyze-webos-older bash -c "cd '$older_copy/apps/client' && '$older_flutter' pub get --offline --enforce-lockfile &&
      '$OLDER_FLUTTER_WEBOS_ROOT/flutter/bin/cache/dart-sdk/bin/dart' analyze lib"
else
  skipped="${skipped:+$skipped
SKIP }analysis with LG's older Flutter, which is not in $OLDER_FLUTTER_WEBOS_ROOT. WEBOS_NDK_VERSION=11.2.0 tool/setup.sh webos fetches it."
fi
run format "$dart" format --page-width 120 --output none --set-exit-if-changed "$root/packages" "$root/apps/client/lib" "$root/apps/client/test" "$root/tool/device"
for package in packages/jellyfin_api packages/core packages/cast apps/client; do
  run "analyze-${package##*/}" "$dart" analyze "$root/$package"
done
run test-jellyfin_api bash -c "cd '$root/packages/jellyfin_api' && '$dart' test"
run test-core bash -c "cd '$root/packages/core' && '$dart' test"
run test-cast bash -c "cd '$root/packages/cast' && '$dart' test"
# TVs draw with Impeller, which makes something else of letters behind the eye.
# Flutter names its cache of compiled tests by the defines. Runs side by side need one each: a compiler that begins with
# a cache half written by another can take all memory.
run test-impeller bash -c "cd '$root/apps/client' && '$flutter_tizen' test --no-pub --enable-impeller --dart-define=TEST_CACHE=impeller test/styled_view_test.dart"
run test-players "$root/tool/test_players.sh"
run test-swift "$root/tool/test_swift.sh"
# Nobody's phone tells Google anything through us, and the switch for Chromecasts promises it. Android builds with nothing
# that is not in that list.
run without-google bash -c "! grep -rnE 'com\.google\.(android\.(gms|datatransport)|firebase)|GoogleCast' \
  '$root/apps/client/android/gradle/verification-metadata.xml' '$root'/apps/client/{ios,macos,apple}"
run icons python3 "$root/tool/make_icons.py" --check
run test-icons python3 "$root/tool/make_icons_test.py"
run test-release python3 "$root/tool/describe_release_test.py"
run test-package-lists python3 "$root/tool/package_lists_test.py"
run test-site "$root/tool/test_site.sh"
run test-tour python3 "$root/tool/device/tour_test.py"
run test-measure-android python3 "$root/tool/device/measure_android_test.py"
run test-measure-ios python3 "$root/tool/device/measure_ios_test.py"
run test-install-ios python3 "$root/tool/device/install_ios_test.py"
# The walk through a Chromecast has no packages of its own.
run analyze-cast-try "$dart" analyze --packages="$root/packages/core/.dart_tool/package_config.json" "$root/tool/device"
run test-cast-try bash -c "cd '$root/packages/core' && '$dart' test ../../tool/device/cast_try_test.dart"

failed=0
for name in "$@"; do
  [[ $known == *" ${name#-} "* ]] || { echo "FAIL no part is called ${name#-}"; failed=1; }
done
for name in $(printf '%s\n' "${!jobs[@]}" | sort); do
  wait "${jobs[$name]}"
  case $? in
    0) echo "ok   $name" ;;
    77) echo "SKIP $(tail -1 "$logs/$name")" ;;
    *) echo "FAIL $name"; tail -40 "$logs/$name"; failed=1 ;;
  esac
done
[ -z "$skipped" ] || echo "SKIP $skipped"
exit $failed
