#!/usr/bin/env bash
# Runs the app on this PC instead of the TV, signed in on a test server, for bridge.py and tour.py: run_here.sh <folder with server.json>
# Its player only pretends. It is made for debugging, so its times only tell which of two ways is the quicker one.
set -euo pipefail
source "$(dirname "$0")/../env.sh"
export SERVER=$1
cd "$root/apps/client"
exec "$flutter_tizen" test --run-skipped --dart-define=DEV_BRIDGE="http://127.0.0.1:${BRIDGE_PORT:-8787}" test/look/bridge_test.dart
