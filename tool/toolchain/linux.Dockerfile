# What the app for Linux is built with. A program does not run on systems older than the one it was built on, so this is the
# oldest one we mean to support.
FROM ubuntu:22.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    ca-certificates clang cmake curl desktop-file-utils file git libgtk-3-dev ninja-build pkg-config squashfs-tools unzip \
    wayland-protocols xz-utils \
    && rm -rf /var/lib/apt/lists/*
