# Code by others

| Folder | From | Changed by us |
| --- | --- | --- |
| `video_player_videohole` | [flutter-tizen/plugins](https://github.com/flutter-tizen/plugins/tree/master/packages/video_player_videohole), version 0.6.3 at commit `03fdad4ef7`, without its example | The player options `prebufferMs` and `rebufferMs`. A position that cannot be read is an error instead of 0. An interruption is an error too. Every player is called on a thread of its own (`player_line.dart`), so that nothing on the screen waits for it. A call that takes long is reported |
| `mpv` | [mpv-player/mpv](https://github.com/mpv-player/mpv/tree/v0.42.0/include/mpv), version 0.42.0. Only the three headers that the windows for Linux and the Mac are built with, which have the ISC licence | Nothing |

The app for Linux also comes with mpv, FFmpeg and what they need, as separate libraries under the LGPL and freer licences. `tool/toolchain/player_sources.txt` says where the source of each is, and `tool/toolchain/player.sh` how it is built and what is changed. The app for Windows comes with the same, and with shaderc and SPIRV-Cross, which prepare what the graphics card draws with: `windows_player_sources.txt` and `windows_player.sh` beside those. The app for the Mac comes with the same as Linux and with OpenSSL: `mac_player_sources.txt` and `mac_player.sh`. What opens it when it is one file is from the AppImage project: `tool/toolchain/appimage.txt` says which version, and `appimage_licences.txt` what is in there.
