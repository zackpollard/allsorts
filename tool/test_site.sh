#!/usr/bin/env bash
# Tries the pages of the folder "site" without a browser. Ends with 77 where there is no Node.js, which tool/check.sh counts as skipped.
set -euo pipefail
if ! command -v node >/dev/null; then
  echo "The pages of the site: there is no Node.js here."
  exit 77
fi
node --test "$(dirname "$0")"/{site,home_page}_test.mjs
