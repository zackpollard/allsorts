#!/usr/bin/env bash
# Installs the newest build, or the package named, on the TV and opens it. Needs Apps2Samsung (https://github.com/Apps2Samsung/Apps2Samsung).
set -euo pipefail
source "$(dirname "$0")/../env.sh"
cli=${APPS2SAMSUNG:?Set APPS2SAMSUNG to the apps2samsung-cli program}
tv=${TV:-$(python3 "$root/tool/device/find_tv.py")}
package=${1:-$(ls -t "$root"/apps/client/build/tizen/tpk/*.tpk | head -1)}
# Packages are named after the app and its version.
app_id=$(basename "$package" | sed -E 's/-[0-9][^-]*\.tpk$//')
"$cli" install "$package" --tv "$tv" --tizen-cert public
"$cli" launch "$app_id" --tv "$tv"
