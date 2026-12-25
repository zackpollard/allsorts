#!/usr/bin/env bash
# Builds the app for Windows, on a PC with Windows that this one reaches with ssh, and brings back the zip and the
# installer: WINDOWS_PC=name@address tool/build_windows.sh [arguments for the build]
# They land in apps/client/build/windows. Over there everything stays in one folder: WINDOWS_FOLDER, or else
# everyfin-build in the home of whoever signs in. tool/build_windows.ps1 does the work, and says what that PC has to have.
# DEV_BRIDGE and APP_SUFFIX are the same as for tool/build_linux.sh.
set -euo pipefail
source "$(dirname "$0")/env.sh"
: "${WINDOWS_PC:?says where to build, as ssh knows it}"
folder=${WINDOWS_FOLDER:-everyfin-build}

# Whatever its command line would make of quotes and spaces.
run_there() {
  ssh "$WINDOWS_PC" powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand \
    "$(printf '%s\n' "\$ErrorActionPreference = 'Stop'; \$ProgressPreference = 'SilentlyContinue'" "$1" | iconv -t UTF-16LE | base64 -w0)"
}
quote() { printf "'%s'" "${1//\'/\'\'}"; }

"$root/tool/build_player.sh" windows
copy=$root/.toolchain/windows
copy_code "$copy"
mkdir -p "$copy/.toolchain"
rsync -a --delete "$root/tool" "$copy/"
rsync -a --delete "$root/.toolchain/windows_player" "$copy/.toolchain/"
code=$(quote "$folder/src")
run_there "if (Test-Path $code) { Remove-Item $code -Recurse -Force }; New-Item -ItemType Directory -Force $code | Out-Null"
tar -C "$copy" -czf - . | ssh "$WINDOWS_PC" tar -xzf - -C "$folder/src"

wishes=
for wish in "$@"; do wishes+=" $(quote "$wish")"; done
run_there "\$env:WINDOWS_TOOLCHAIN = Join-Path (Resolve-Path $(quote "$folder")) 'toolchain'
\$env:DEV_BRIDGE = $(quote "${DEV_BRIDGE:-}"); \$env:APP_SUFFIX = $(quote "${APP_SUFFIX:-}")
& $(quote "$folder/src/tool/build_windows.ps1")$wishes"

out=$root/apps/client/build/windows
mkdir -p "$out"
rm -f "$out"/everyfin-*
scp -q "$WINDOWS_PC:$folder/src/apps/client/build/windows/everyfin-*" "$out/"
du -h --apparent-size "$out"/everyfin-*
