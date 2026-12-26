#!/usr/bin/env bash
# Tests the rules in Swift that need neither a device nor anything that only Apple has, on a Mac or on any other computer
# with a Swift compiler. SWIFTC names one that is not on the path. A Mac also looks for services, on itself only.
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
parts=("$client"/{apple/PictureArea,ios/Runner/{Light,Portion,Watch},ios/Tests/main}.swift)
if [ "$(uname)" = Darwin ]; then parts+=("$client/apple/ServiceSearch.swift"); fi
"$swiftc" -o "$tests" "${parts[@]}"
"$tests" "$client/test/picture_areas.json"
