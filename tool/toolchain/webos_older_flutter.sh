#!/usr/bin/env bash
# Usage: webos_older_flutter.sh <copy of apps/client>. Changes that copy, so that LG's Flutter 3.38 can build it. That one is
# a year older than the others, wants older packages, and knows three things by another name. What else is new to it, its
# compiler finds, and tool/check.sh with it.
set -euo pipefail
cp "$1/webos/pubspec_3.38.lock" "$1/pubspec.lock"
# Nobody builds the app for Linux with it.
rm -rf "$1"/lib/platform/linux "$1"/lib/main_linux.dart
grep -rlE 'TickerMode\.valuesOf|[sS]crollCacheExtent|FontWeight\(|hide RepeatMode' --include='*.dart' "$1/lib" | xargs sed -i -E '
  s/ hide RepeatMode;/;/
  s/TickerMode\.valuesOf\(([^()]+)\)\.enabled/TickerMode.of(\1)/g
  /^export .* show ScrollCacheExtent;$/d
  s/(const )?ScrollCacheExtent\.pixels\(([^()]+)\)/0.0 + \2/g
  s/scrollCacheExtent:/cacheExtent:/g
  s/([^A-Za-z.])FontWeight\(([a-z.]+)\)/\1FontWeight.values[(\2 \/ 100).round().clamp(1, 9) - 1]/g'
