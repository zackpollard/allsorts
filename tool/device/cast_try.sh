#!/usr/bin/env bash
# Walks a Chromecast through all that the app would ask of it. cast_try.dart says how, and what comes of it.
set -euo pipefail
source "$(dirname "$0")/../env.sh"
exec "$dart" --packages="$root/packages/core/.dart_tool/package_config.json" "$root/tool/device/cast_try.dart" "$@"
