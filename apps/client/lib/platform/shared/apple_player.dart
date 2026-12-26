import 'package:core/core.dart' show NextSong;

import 'system_player.dart';
import 'video_hole.dart';

/// Apple's player, AVPlayer, reached through `Videos.swift`.
class ApplePlayer extends SystemPlayer {
  ApplePlayer(super.logger) : super(name: 'AVPlayer');

  /// The screen stays as it is for every video, but a song that nobody opens has to go.
  @override
  void rest() => SystemPlayer.channel.invokeMethod<void>('rest').ignore();

  @override
  void expect(NextSong? next) =>
      SystemPlayer.channel.invokeMethod<void>('expect', {'uri': next?.uri.toString(), 'volume': next?.volume}).ignore();

  /// `PictureView.swift` finds the place for it, so that the picture turns together with the device.
  @override
  void placePicture() {
    if (pictureSize.value case final picture?) {
      SystemPlayer.channel.invokeMethod<void>('place', {
        'width': picture.width,
        'height': picture.height,
        'shape': shape.value.name,
        if (partOfWindow(frame) case final part?) 'part': [part.left, part.top, part.width, part.height],
      }).ignore();
    }
  }
}
