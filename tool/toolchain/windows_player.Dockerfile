# What the player for Windows is built with, by tool/toolchain/windows_player.sh. The compiler is one of the sources that
# the script fetches.
FROM ubuntu:22.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    build-essential ca-certificates cmake curl nasm ninja-build pkg-config python3 python3-jinja2 xz-utils && \
    rm -rf /var/lib/apt/lists/*
