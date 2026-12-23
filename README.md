# Allsorts

A native Jellyfin client: one app for every platform, starting with Samsung TVs from 2021.

It is still being built, and nothing is released yet. The design, and what has been tested on a real TV, is in [docs/design.md](docs/design.md).

## Licence

[Mozilla Public License 2.0](LICENSE). Code by others keeps its own licence: see [third_party](third_party/README.md) and `apps/client/assets/licences`. Allsorts is not made by the Jellyfin project.

## Working on it

You need Linux, Docker, Python 3 and ffmpeg.

| Task | Command |
| --- | --- |
| Install the pinned toolchain | `tool/setup.sh` |
| Check everything | `tool/check.sh` |
| Build the TV app | `tool/build_tizen.sh` |
| Build the package for a release | `tool/release.sh` |
| Install it on a TV in Developer Mode | `APPS2SAMSUNG=<apps2samsung-cli> tool/device/install.sh` |
| Start a private Jellyfin with generated films | `tool/test_server/start.py .test-server` |
| Drive the app on the TV from the PC | `tool/device/bridge.py`, which explains itself |
| Time the app, and compare with before a change | `tool/device/tour.py`, which explains itself |
