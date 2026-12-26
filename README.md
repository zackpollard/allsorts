<img src="docs/icon.svg" alt="" width="96">

# Everyfin

A native Jellyfin client: one app for every platform, starting with Samsung TVs from 2021.

It plays films, series, live TV, recordings, music, photos and books, for everyone in the house. What it does and does not do yet, next to the official app, is in [docs/parity.md](docs/parity.md).

## Trying it on a Samsung TV

This is a test version. It has run on one TV so far, The Frame of 2021, and is made for every Samsung TV from 2021 on (Tizen 6.0). It is in English, and not in Samsung's app store.

1. Download [`everyfin.tpk`](https://github.com/zackpollard/everyfin/releases/latest/download/everyfin.tpk).
2. Put the TV in Developer Mode: [how that goes](https://github.com/Apps2Samsung/Apps2Samsung/wiki/FAQ#-how-to-enable-developer-mode-on-your-tv).
3. Open [Apps2Samsung](https://github.com/Apps2Samsung/Apps2Samsung) on a computer or phone in the same network, pick the TV, pick the file and press Install.

Install the next version the same way, over the old one, and everybody stays signed in. Beside the version, the settings say when a new one is out.

**TVs from 2023 on** want to know who installs an app. Nobody has tried Everyfin on one of them yet. This is what others say about their apps:

- The first time, Apps2Samsung opens a page in the browser of the computer or phone, where you sign in with a Samsung account. Any account will do. Nobody signs in on the TV.
- Export the certificate that it makes then, and keep it. The TV takes the next version only with the same one. With another one you have to remove Everyfin first, and everybody has to sign in again.
- If the remote has no digits, press its key 123 to type 12345. On Tizen 10, go down to "App Settings" before you type.
- If Apps2Samsung does not find the TV, pull its plug for a minute. The power button only puts it to sleep.
- A large update of the TV can remove Everyfin, as the one from Tizen 9 to 10 does. If your TV offers that one, take it first.

**TVs up to 2020** cannot run it, because Samsung blocks what it is made with there. A stick or box with Android TV or Fire TV, plugged into such a TV, is a way around that.

## Trying it on a Fire TV or Android TV

It is one file, [`everyfin.apk`](https://github.com/zackpollard/everyfin/releases/latest/download/everyfin.apk), for TVs, sticks and boxes with Android TV, Google TV or Fire TV, from Android 7.1 on. So far it has run on one TV, with Android 11, and in emulators. Nobody has tried it on a Fire TV yet, so those steps are only what others describe. The menus can have slightly different names on yours.

On a Fire TV, first see whether it can have the app: open Settings, then "My Fire TV" (on a TV with Fire TV built in, "Device & Software"), then "About". "Software Version" has to say "Fire OS" and 6 or more. If it says "OS" without "Fire", the device takes apps from Amazon's shop alone.

1. Install the app "Downloader" from the app store of the TV.
2. Allow Downloader to install apps.
   - **Fire TV:** in "About", press OK on the name of the device seven times. Go back once and open "Developer Options", then "Install unknown apps", and turn on Downloader.
   - **Android TV and Google TV:** wait until the TV says that Downloader may not do that. Choose "Settings" there, and turn it on. If the TV has no such button, open Settings, "Apps", "Security & Restrictions", "Unknown sources". On older ones "Security & Restrictions" is in "Device Preferences".
3. Open Downloader and type `https://github.com/zackpollard/everyfin/releases/latest/download/everyfin.apk`. It fetches the newest version. The TV asks whether to install it, and may have "Cancel" selected, so go to "Install".
4. Downloader then offers to delete the file. Do that: the app stays.

You need Downloader only once. The app says when a new version is there. Press Install, and it fetches and installs that itself, over the old one. Many TVs ask once more, as they did with Downloader. Everybody stays signed in. The first time, it opens the page where you allow Everyfin what you allowed Downloader before. Turn it on there and go back.

If that does not work, open the address from step 3 in Downloader again: it always leads to the newest version.

If films do not play from a server with `https`, although the menus work: Android before 10, which is Fire OS 6 and 7, needs a server that allows TLS 1.2 and not only 1.3.

## Trying it on an Android phone or tablet

It is for Android 7.1 and later, and the same file as for a TV. So far it has mostly run in emulators, and hardly on real phones and tablets. The menus can have slightly different names on yours.

1. On the phone, download [`everyfin.apk`](https://github.com/zackpollard/everyfin/releases/latest/download/everyfin.apk). The browser may say that such a file can do harm, and asks whether you want it all the same.
2. Open the file. The first time, Android does not let your browser install apps. Press "Settings" there, allow it, and go back. On Android 7.1 that is "Unknown sources", in the settings under "Security".
3. Press "Install". If Google Play Protect says that it does not know the app, look for "Install anyway", which can be behind "More details".

The app says when a new version is there. Press Install, and it fetches and installs that itself, over the old one. The first time, it opens the page where you allow Everyfin what you allowed the browser before. Everybody stays signed in.

## Trying it in a car

On a phone with Android, music, audiobooks and the sound of films, series and channels also play through Android Auto. That has to be told once that it may show an app from outside of Google's store: [docs/car.md](docs/car.md).

## Trying it on a Mac

It is for Macs with Apple silicon (M1 and later) and macOS 12 or later. So far it has run on one Mac, with macOS 26. Nobody has tried it on an older one yet.

1. Download [`everyfin.dmg`](https://github.com/zackpollard/everyfin/releases/latest/download/everyfin.dmg), open it, and drag Everyfin onto the folder beside it.
2. Open Everyfin from your Applications. macOS says that it could not check the app, because nobody paid Apple for that. Press Done, not Move to Bin.
3. Open System Settings, Privacy & Security, and scroll down to Security. Beside the line about Everyfin, press Open Anyway, then confirm it with your password or your finger. The button is only there for an hour after step 2.
4. From macOS 15 on, it also asks whether Everyfin may find devices on your local network. Allow it, or it cannot reach a server in your home.

The app says when a new version is there, and opens the page to download it from. All this comes again with it. On macOS 14 and earlier there is a shorter way for steps 2 and 3: hold Ctrl, click the app, and choose Open, twice if need be.

## Trying it on an iPhone or iPad

It is for iOS 15 and iPadOS 15 or later. So far it has run on one iPad and on simulated devices, and nobody has tried it on a real iPhone yet. Nobody has put it on a device in the way below either: those steps are what the makers of AltStore and SideStore describe.

Apple lets an app from outside its store onto a device only after someone has signed it. [AltStore Classic](https://altstore.io) and [SideStore](https://sidestore.io) do that for free, with an Apple ID. Make one just for this: now and then Apple has locked those that such programs use.

1. Set up AltStore or SideStore, as their pages explain. Both need a computer the first time.
2. Download [`everyfin.ipa`](https://github.com/zackpollard/everyfin/releases/latest/download/everyfin.ipa) on the iPhone or iPad and open it with that app.
3. Open Everyfin. It asks whether it may find devices on your local network. Allow it, or it cannot reach a server in your home.

The signature lasts 7 days. AltStore signs again by itself while the computer is on and in the same network, and SideStore does it on the device. If the 7 days are over, Everyfin no longer opens until it is signed again. Nothing it keeps is lost. Beside the version, the settings say when a new one is out. With a free Apple ID there can be 3 such apps on a device, and AltStore or SideStore is one of them.

## Trying it on Windows

It is for Windows 11, and Windows 10 from version 1809 on, on a PC with a 64-bit processor from Intel or AMD. So far it has only played in virtual PCs, with Windows 10 and with 11. Nobody has tried yet how it does with a real graphics chip, or on a screen with HDR.

1. Download [`everyfin-windows-x64-setup.exe`](https://github.com/zackpollard/everyfin/releases/latest/download/everyfin-windows-x64-setup.exe). The browser may say that hardly anybody downloads this file, and wants to be told to keep it. In Edge, point at the file, press the three dots and "Keep", then the arrow beside "Delete" and "Keep anyway".
2. Open it. Windows says "Windows protected your PC", because nobody paid for a certificate that it knows. Press "More info", then "Run anyway".
3. Press Install. It is only for you, so nobody asks for the password of an administrator, and nothing else is installed. Everyfin is in the start menu after that.

If you made the certificate of your server yourself, add the authority behind it to Windows first. If Everyfin was open then, close it and open it again: it reads those of Windows only when it starts.

The app says when a new version is there, and opens the page to download it from. Install it the same way, over the old one, and everybody stays signed in. Steps 1 and 2 come again with every version. If Everyfin is open then, Setup has one page more, on which Next closes it. To remove the app, go to Settings, Apps. It asks whether your settings and sign-ins should go too.

If you would rather install nothing, take [`everyfin-windows-x64.zip`](https://github.com/zackpollard/everyfin/releases/latest/download/everyfin-windows-x64.zip), extract all of it to wherever you like, and open `everyfin.exe` in there. The same warning comes once.

On some PCs that came with Windows 11, Smart App Control is switched on. It blocks every program it does not know, and has no button to allow one. The app cannot run there until it is in the Microsoft Store.

## Trying it on Linux

It is for PCs with a 64-bit processor from Intel or AMD, and for Ubuntu 22.04, Debian 12, Fedora 36, Arch, and what is newer or made from these. So far it has run on one PC, with Arch and a graphics chip from Intel, and it starts on a bare Ubuntu 22.04, Debian 12 and Fedora 45. Nobody has tried it with a graphics chip from AMD or NVIDIA yet.

1. Download [`everyfin-x86_64.AppImage`](https://github.com/zackpollard/everyfin/releases/latest/download/everyfin-x86_64.AppImage), and put it where it can stay, such as a folder `Applications` in your home.
2. Allow it to run: click it with the other button, choose Properties, and switch on "Executable as Program" or "Is executable". In a terminal that is `chmod +x everyfin-*.AppImage`.
3. Open it. Nothing is installed, and nobody asks for a password.

To have it in the menu of your desktop, open the file with [Gear Lever](https://flathub.org/apps/it.mijorus.gearlever). That also finds a place for it and allows it to run.

The app says when a new version is there, and opens the page to download it from. Put it in the place of the old one, and everybody stays signed in. To remove the app, delete the file. Your settings and sign-ins are in `~/.local/share/org.everyfin`, and pictures it has kept in `~/.cache/org.everyfin`. If you used Gear Lever, remove the app there first.

If nothing happens when you open it, open it in a terminal: it says what is missing. "Cannot mount AppImage" means that FUSE is missing: install the package `fuse3`.

If you cannot install that, open a terminal in the folder with the file, and start it once with `--appimage-extract`. That makes a folder `squashfs-root`, and `AppRun` in there opens the app. The file is no longer needed then. To remove the app, or before you do the same with the next version, delete that folder.

## When something is wrong

Settings, About Everyfin, Send a report puts what the app did on your own Jellyfin server, without passwords or addresses. Attach that file to an [issue](https://github.com/zackpollard/everyfin/issues) and say which device you have and what happened. The app sends nothing of what you do to anyone but the servers you sign in to.

It asks one other place: about once a day every device looks on this project's page at GitHub whether there is a new version. You cannot switch that off. The question is the same from everybody and has nothing about you, your device or your server in it. GitHub sees the internet address of your home and the time, as every web page does that you open. If you press Install or open the download page, it sees that as well.

## Licence

[Mozilla Public License 2.0](LICENSE). Code by others keeps its own licence: see [third_party](third_party/README.md) and `apps/client/assets/licences`. Everyfin is not made by the Jellyfin project.

## Working on it

You need Linux, Docker, Python 3, rsync and ffmpeg. The design, and what has been tested on a real TV, is in [docs/design.md](docs/design.md).

| Task | Command |
| --- | --- |
| Install the pinned toolchain | `tool/setup.sh` |
| Check everything | `tool/check.sh` |
| Build the app for Samsung TVs | `tool/build_tizen.sh` |
| Build the packages for Samsung TVs, Linux and Android TV as for a release | `tool/release.sh` |
| Say what is new in a version, for the page of the release and for the app | A line or two in [docs/news.md](docs/news.md) |
| Have GitHub build the packages for every device, and keep them as a draft | `git tag v<version>`, then `git push origin v<version>` |
| Build the app for Linux, with a player of its own, as a folder and as one file | `tool/build_linux.sh` |
| Build the app for Android TV | `tool/build_android.sh` |
| Build the app for LG TVs, once you have accepted [the contract of LG's NDK](https://github.com/lg-flutter-webos/ndk) | `WEBOS_NDK_ACCEPT_EULA=1 tool/setup.sh webos`, then `tool/build_webos.sh` |
| Build the app for a Mac, with a player of its own, on a Mac with Xcode | `tool/setup.sh macos`, then `tool/build_macos.sh` |
| Build the app for iPhones and iPads, on a Mac with Xcode | `tool/setup.sh ios`, then `tool/build_ios.sh` |
| The same from another computer, on a Mac that `ssh` reaches | `MAC=<name@address> tool/build_ios.sh` |
| Build the app for Windows from Linux, on a PC with Microsoft's Build Tools that `ssh` reaches | `WINDOWS_PC=<name@address> tool/build_windows.sh` |
| The same on that PC, with the player that `tool/build_player.sh windows` made on Linux | `powershell -ExecutionPolicy Bypass -File tool\build_windows.ps1` |
| Try a real player with real videos | `tool/test_players.sh` |
| Try the player for LG TVs with them, on such a TV | `tool/test_webos_player.sh`, which explains itself |
| Click in the app that was built for a Mac, on that Mac | `tool/test_mac_mouse.sh` |
| Run the app for LG TVs on this PC, with a pretended TV around it | `tool/device/webos_on_pc.sh`, which explains itself |
| Install it on a TV in Developer Mode | `APPS2SAMSUNG=<apps2samsung-cli> tool/device/install.sh` |
| Start a private Jellyfin with generated films | `tool/test_server/start.py .test-server` |
| Drive the app on the TV from the PC | `tool/device/bridge.py`, which explains itself |
| Time the app, and compare with before a change | `tool/device/tour.py`, which explains itself |
| Find out what a Chromecast makes of us | `tool/device/cast_try.sh`, which explains itself |
| Do things to a simulated iPhone or iPad: install, start, fingers and keys, take a picture, read what is there and the log | `tool/device/ios.sh`, which explains itself |
| Put it on an iPhone or iPad of your own, signed with your Apple Account in Xcode, on that Mac | `tool/device/install_ios.sh`, which explains itself |
| Do things to an Android device: install, start, press keys, take a picture | `tool/device/android.sh`, which explains itself |
| Find out how the app does on an Android device, by itself in twenty to thirty minutes, or which keys of its remote arrive | `tool/device/measure_android.py`, which explains itself |
| The same on an iPad or iPhone, in less than twenty minutes and without a sound | `tool/device/measure_ios.py`, which explains itself |
