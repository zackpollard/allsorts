import 'package:core/core.dart' show NextSong;
import 'package:flutter/widgets.dart';

import '../../picture_area.dart';
import '../shared/system_player.dart';

/// The player of Google for Android, Media3, reached through `Videos.kt`.
class AndroidPlayer extends SystemPlayer with WidgetsBindingObserver {
  AndroidPlayer(super.logger) : super(name: 'Media3') {
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void rest() => SystemPlayer.channel.invokeMethod<void>('rest').ignore();

  @override
  void expect(NextSong? next) {}

  @override
  void placePicture() {
    if (pictureSize.value case final Size picture) {
      final screen = WidgetsBinding.instance.platformDispatcher.views.first.physicalSize;
      final area = pictureArea(picture: picture, screen: screen, shape: shape.value);
      final (left, top) = (area.left.round(), area.top.round());
      SystemPlayer.channel.invokeMethod<void>('place', {
        'left': left,
        'top': top,
        'width': area.right.round() - left,
        'height': area.bottom.round() - top,
      }).ignore();
    }
  }

  @override
  void didChangeMetrics() => placePicture();
}
