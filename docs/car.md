# Trying it in a car

Allsorts plays music and audiobooks through Android Auto, and the sound of films, series and channels: the phone does the work, and the car shows it. This is for a car or a radio with Android Auto, by cable or without, and a phone or tablet with Android 9 or later that has Allsorts on it. It has only been tried with a program that behaves like a car so far, never in a real one. So the steps with Android Auto itself are what Google describes, and the menus can have slightly different names on yours.

## Letting Android Auto show it

Android Auto shows an app only when it came from Google's store. Allsorts does not, so it has to be told once:

1. On the phone, open Settings and search for "Android Auto". That opens the settings of Android Auto.
2. Scroll down to "Version" and tap it. Then tap "Version and permission info" ten times, until it asks whether to allow the development settings. Agree.
3. Open the menu at the top right, then "Developer settings". Turn on "Unknown sources".
4. Unplug the phone from the car and plug it in again. Allsorts is among the apps in the car. If it is not, look for it under "Customize launcher" in the settings of Android Auto.

If Allsorts is gone from the car one day, look at step 3 again: an update of Android Auto may have turned it off.

Open Allsorts on the phone and sign in before you drive. After that the phone can stay in your pocket, locked. The car plays the music of whoever used Allsorts on the phone last, and does not ask for a PIN. What that person may see at home, they find in the car as well, under Films & TV.

A phone that is connected by Bluetooth alone has the title in the car and its buttons work, but there are no lists to choose from.

## Saying it

Press the button for the voice on the wheel and say what you want, with the name of the app at the end: "Play Harbour on Allsorts". It finds songs, albums, artists, playlists, books, films, series and channels by their names. "Play Allsorts" goes on with what was on last.

## Without a car

Google has a program for a computer that behaves like the screen of a car, the [Desktop Head Unit](https://developer.android.com/training/cars/testing/dhu). It comes with Android Studio (SDK Manager, SDK Tools, "Android Auto Desktop Head Unit Emulator"), and Google wants you to accept its licence for that. It needs a real phone, because Android Auto does not run in an emulator:

1. Do the steps above. In the menu of the settings of Android Auto, choose "Start head unit server".
2. Connect the phone by cable, with USB debugging turned on, and run `adb forward tcp:5277 tcp:5277`.
3. Start `desktop-head-unit` from the folder `extras/google/auto` of the SDK. `day` and `night` in its console switch between light and dark, and `mic play harbour.wav` says something to it.

What to look at then is in [requirements.md](requirements.md) under "In the car".

## A car with Android built in

Such a car (Google calls it Android Automotive, or "Google built-in") needs no phone: it runs the app itself. Allsorts is made for that: while the car is parked it shows everything, films in their picture as well, and only the sound of them goes on while it drives. But these cars take apps from Google's store only, and Allsorts is not there. So there is no way to get it into one today, and it has only been tried with Google's emulator of such a car.

What a phone brings into a car with Android Auto stays lists and sound, also while it is parked.

To try it, make a device of the kind "Automotive" in the Device Manager of Android Studio (Android 14 or newer; Google wants you to accept the licence of its image) and install the file with `adb install`. In the menu of the emulator under "Car data", a speed above zero with the gear D has the car drive, and the gear P parks it.
