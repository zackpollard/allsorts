import 'package:core/core.dart';

import '../shared/system_player.dart';

/// Apple's player, AVPlayer, reached through `Videos.swift`.
class IosPlayer extends SystemPlayer {
  IosPlayer(super.logger) : super(name: 'AVPlayer');

  /// The server lists each film in HDR a second time, converted to ordinary colours. On a screen without HDR AVPlayer
  /// takes that one, and the server gets to work on something that the screen can do by itself. So AVPlayer gets the list
  /// behind the first entry, which is about the film as it is. That also saves asking for the other.
  static Uri findPieces(Uri uri, {required bool isGrowing}) {
    final segments = uri.pathSegments;
    return segments.lastOrNull == 'master.m3u8'
        ? uri.replace(pathSegments: [...segments.take(segments.length - 1), isGrowing ? 'live.m3u8' : 'main.m3u8'])
        : uri;
  }

  @override
  Future<PlayerSession> open(Uri uri, {bool isGrowing = false, ExpectedPicture? picture, bool hasSound = false}) =>
      super.open(
        findPieces(uri, isGrowing: isGrowing),
        isGrowing: isGrowing,
        picture: picture,
        hasSound: hasSound,
      );

  /// The screen stays as it is for every video.
  @override
  void rest() {}

  /// `PictureView.swift` finds the place for it, so that the picture turns together with the device.
  @override
  void placePicture() {
    if (pictureSize.value case final picture?) {
      SystemPlayer.channel.invokeMethod<void>('place', {
        'width': picture.width,
        'height': picture.height,
        'shape': shape.value.name,
      }).ignore();
    }
  }
}
