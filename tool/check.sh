#!/usr/bin/env bash
# Everything that has to be green: format, analysis, tests, and generated code that matches its source.
set -uo pipefail
source "$(dirname "$0")/env.sh"
mkdir -p "$root/.toolchain"
logs=$(mktemp -d -p "$root/.toolchain")
trap 'rm -rf "$logs"' EXIT
declare -A jobs

run() {
  local name=$1; shift
  "$@" >"$logs/$name" 2>&1 &
  jobs[$name]=$!
}

generated() {
  cd "$root/packages/jellyfin_api" && cp lib/src/*.g.dart "$logs/" && "$dart" run tool/generate.dart || return 1
  for file in lib/src/*.g.dart; do cmp "$file" "$logs/$(basename "$file")" || return 1; done
}

generated >"$logs/generated.log" 2>&1 || { cat "$logs/generated.log"; echo "FAIL generated code was out of date"; exit 1; }
run format "$dart" format --page-width 120 --output none --set-exit-if-changed "$root/packages" "$root/apps/client/lib" "$root/apps/client/test"
for package in packages/jellyfin_api packages/core apps/client; do
  run "analyze-${package##*/}" "$dart" analyze "$root/$package"
done
run test-jellyfin_api bash -c "cd '$root/packages/jellyfin_api' && '$dart' test"
run test-core bash -c "cd '$root/packages/core' && '$dart' test"
run test-client bash -c "cd '$root/apps/client' && '$flutter' test"
# TVs draw with Impeller, which makes something else of letters behind the eye.
run test-impeller bash -c "cd '$root/apps/client' && '$flutter' test --enable-impeller test/styled_view_test.dart"
run test-tour python3 "$root/tool/device/tour_test.py"

failed=0
for name in $(printf '%s\n' "${!jobs[@]}" | sort); do
  if wait "${jobs[$name]}"; then
    echo "ok   $name"
  else
    echo "FAIL $name"; tail -40 "$logs/$name"; failed=1
  fi
done
exit $failed
