# Allsorts

A native Jellyfin client: one app for every platform, starting with Samsung TVs from 2021.

It plays films, series, live TV, recordings, music, photos and books, for everyone in the house. What it does and does not do yet, next to the official app, is in [docs/parity.md](docs/parity.md).

## Trying it on a Samsung TV

This is a test version. It has run on one TV so far, The Frame of 2021, and is made for every Samsung TV from 2021 on (Tizen 6.0). It is in English, and not in Samsung's app store.

1. Download `allsorts-<version>.tpk` from [Releases](https://github.com/zackpollard/allsorts/releases).
2. Put the TV in Developer Mode: [how that goes](https://github.com/Apps2Samsung/Apps2Samsung/wiki/FAQ#-how-to-enable-developer-mode-on-your-tv).
3. Open [Apps2Samsung](https://github.com/Apps2Samsung/Apps2Samsung) on a computer or phone in the same network, pick the TV, pick the file and press Install.

Install the next version the same way, over the old one, and everybody stays signed in.

Something wrong? Settings, About Allsorts, Send a report puts what the app did on your own Jellyfin server, without passwords or addresses. Attach that file to an [issue](https://github.com/zackpollard/allsorts/issues) and say which TV you have and what happened. The app itself sends nothing to anyone but the servers you sign in to.

## Licence

[Mozilla Public License 2.0](LICENSE). Code by others keeps its own licence: see [third_party](third_party/README.md) and `apps/client/assets/licences`. Allsorts is not made by the Jellyfin project.

## Working on it

You need Linux, Docker, Python 3, rsync and ffmpeg. The design, and what has been tested on a real TV, is in [docs/design.md](docs/design.md).

| Task | Command |
| --- | --- |
| Install the pinned toolchain | `tool/setup.sh` |
| Check everything | `tool/check.sh` |
| Build the app for Samsung TVs | `tool/build_tizen.sh` |
| Build the packages for a release | `tool/release.sh` |
| Build the app for Linux, with a player of its own | `tool/build_linux.sh` |
| Build the app for Android TV, which cannot play anything yet | `tool/build_android.sh` |
| Try a real player with real videos | `tool/test_players.sh` |
| Install it on a TV in Developer Mode | `APPS2SAMSUNG=<apps2samsung-cli> tool/device/install.sh` |
| Start a private Jellyfin with generated films | `tool/test_server/start.py .test-server` |
| Drive the app on the TV from the PC | `tool/device/bridge.py`, which explains itself |
| Time the app, and compare with before a change | `tool/device/tour.py`, which explains itself |
