#!/usr/bin/env bash
# Tests the rules in Swift that need neither a device nor anything that only Apple has, on a Mac or on any other computer
# with a Swift compiler. SWIFTC names one that is not on the path.
# Ends with 77 where there is none, which tool/check.sh counts as skipped.
set -euo pipefail
source "$(dirname "$0")/env.sh"
swiftc=${SWIFTC:-swiftc}
if ! command -v "$swiftc" >/dev/null; then
  echo "The tests in Swift: there is no swiftc here."
  exit 77
fi

client=$root/apps/client
tests=$root/.toolchain/swift-tests
"$swiftc" -o "$tests" "$client"/{apple/PictureArea,ios/Runner/Watch,ios/Tests/main}.swift
"$tests" "$client/test/picture_areas.json"
