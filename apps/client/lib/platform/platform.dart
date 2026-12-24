import 'dart:async';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// Pictures from servers. Those that are kept stay on this device as long as there is room.
abstract interface class PictureStore {
  /// From here, or else from the server, wherever that is by now. One that is not the server's own [isOutside] and comes
  /// from its address as it is. Throws [ServerUnreachable] when it cannot be reached, and a [NetworkImageLoadException]
  /// when there is no such picture.
  Future<Uint8List> load(Uri uri, {required String serverId, bool isOutside = false, bool isKept = true});

  /// Forgets one picture. Returns whether it was here.
  Future<bool> drop(Uri uri, {required String serverId});

  /// Forgets all pictures of a server.
  Future<void> removeServer(String serverId);
}

/// What goes on while nobody can see the app.
enum WhileHidden { nothing, music, everything }

/// The window filling the screen it is on, with nothing around it.
abstract interface class FullScreen {
  /// Also follows when the desktop does it by itself.
  Observable<bool> get isOn;

  Future<void> set({required bool isOn});
}

/// What the app does itself of what its menus offer.
enum MenuChoice { settings, undo, redo, cut, copy, paste, selectAll, search, zoomReset, zoomIn, zoomOut }

/// The menus that a Mac has at the top of the screen.
abstract interface class AppMenus {
  Stream<MenuChoice> get chosen;

  /// Everything else is grey until this is called again.
  void offer(Set<MenuChoice> choices);
}

/// Falling asleep and waking up, on a device that says so beforehand.
abstract interface class SleepWatch {
  /// The device waits a moment for [onSleep], and calls [onWake] once someone is there again. Returns what ends this.
  void Function() listen({required Future<void> Function() onSleep, required void Function() onWake});
}

extension ToggleFullScreen on FullScreen {
  void toggle() => unawaited(set(isOn: !isOn.value));
}

/// What people can use the app with, besides a remote.
typedef AtHand = ({bool touch, bool pointer, bool keyboard});

/// Everything a platform does its own way. Shared code never asks which platform
/// it is on; it reads what is supplied here.
abstract interface class ClientPlatform {
  /// How this device is listed on the server.
  String get deviceName;

  /// Changes when the device is updated. What was found out by trying holds only until then.
  String get software;

  KeyValueStore get store;

  DeviceClock get clock;

  /// Goes by [now], because the device may not know the time. [addressesOf] says where the
  /// server with an ID is.
  PictureStore openPictures(DateTime Function() now, {required KnownAddresses? Function(String serverId) addressesOf});

  /// Read each time it is hidden, because a computer can hide it behind other windows or close its own.
  WhileHidden get whileHidden;

  /// Whether the app has its window. Null where it ends with that, or never had one.
  Observable<bool>? get hasWindow;

  /// Null where the app is out of sight before the device sleeps.
  SleepWatch? get sleep;

  /// Whether people look at it from an arm away, and not from across the room.
  bool get isNear;

  /// Whether people sit right in front of it, with a mouse and a keyboard, and not across the room.
  bool get isAtDesk;

  /// Whether the highlight goes along with a mouse, and its other buttons do something.
  bool get followsMouse;

  /// What there is of it at the moment. That changes when a keyboard is connected or a mouse is switched off.
  Observable<AtHand> get atHand;

  /// Where the system has the buttons of the window in front of the app, in points of the screen. The value is null while
  /// they are nowhere there.
  Observable<Rect?> get windowButtons;

  /// Null where the app always fills the screen.
  FullScreen? get fullScreen;

  /// Null where the app has none outside of its window.
  AppMenus? get menus;

  /// How many bytes of memory pictures may take.
  int get pictureMemory;

  /// What this device can show and play right now. That changes when a receiver is switched on, or when the window goes to
  /// another screen, so whoever needs it asks each time.
  PlaybackCapabilities get capabilities;

  VideoPlayer get player;

  /// False from when a video finds nowhere to send its sound until there is something. Null where that cannot happen.
  Observable<bool>? get hasSoundOutput;

  /// Null where the player cannot be given lists of our own.
  PlaylistRelay? get relay;

  ServerDiscovery get discovery;

  /// Null where the app does not ask, because the device usually stays where it is.
  Network? get network;

  /// Null where this app cannot open another.
  OtherApps? get otherApps;

  /// Null where the device shows nothing of what plays outside of the app that plays it.
  MediaControls? get mediaControls;

  /// The moving picture, filling the space it is given.
  Widget buildVideo(BuildContext context);

  /// Called with true when a video starts to move, and with false once it no longer does. Between the two, the device
  /// must neither darken the screen nor put something of its own over it. The same goes for music and for a slideshow
  /// where [screensaverHidesApp].
  Future<void> keepScreenOn({required bool isOn});

  /// Whether the screensaver of the device puts the app out of sight, and so ends what [whileHidden] does not let go on.
  bool get screensaverHidesApp;

  /// Whether the device ended the app while it was out of sight, and starts it once more for someone who comes back to
  /// it. Null where it does not say.
  bool? get isComingBack;

  /// Whether Back on the first screen asks before it closes the app. At a desk it does not close it.
  bool get asksBeforeExit;

  Future<void> exit();

  /// What can be done here about a new version of the app. Null where somebody else sees to that, such as a shop.
  Future<VersionWay?> findVersionWay();
}
