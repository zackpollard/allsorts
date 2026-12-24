# What the player for Linux is built with. Like the app, it does not run on systems older than this one.
FROM ubuntu:22.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    build-essential ca-certificates curl libasound2-dev libdrm-dev libegl-dev libfreetype-dev libfribidi-dev \
    libgles-dev libgnutls28-dev libharfbuzz-dev libpulse-dev libva-dev libvulkan-dev nasm ninja-build patchelf pkg-config \
    python3 python3-jinja2 xz-utils zlib1g-dev && rm -rf /var/lib/apt/lists/*
