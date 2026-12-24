import '../shared/system_player.dart';

/// Apple's player, AVPlayer, reached through `Videos.swift`.
class IosPlayer extends SystemPlayer {
  IosPlayer(super.logger) : super(name: 'AVPlayer');

  /// The screen stays as it is for every video.
  @override
  void rest() {}

  @override
  void expect(NextSong? next) {}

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
