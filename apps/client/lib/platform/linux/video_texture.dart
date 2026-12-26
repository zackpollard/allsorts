import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../picture_area.dart';
import '../../theme.dart';
import '../shared/mpv/mpv.dart';
import '../shared/mpv/mpv_player.dart';

/// The picture of mpv within the app's own, drawn by `linux/runner/video_texture.cc`. Such pictures have ordinary colours
/// only: for HDR this would have to be a surface below the app.
class VideoTexture implements MpvScreen {
  /// How mpv has to be told to draw here. It hands over each picture 20 ms before it is due, because it is only seen with
  /// the next one of the interface.
  static const options = {'vo': 'libmpv', 'hwdec': 'auto-safe', 'video-timing-offset': '0.02'};

  static const _channel = MethodChannel('client/video');

  /// Null until there is one.
  ValueListenable<int?> get id => _id;
  final _id = ValueNotifier<int?>(null);

  @override
  Future<void> attach(Mpv mpv) async {
    try {
      _id.value = await _channel.invokeMethod<int>('attach', mpv.address);
    } on PlatformException catch (error) {
      throw PlayerException('Nothing to draw on: ${error.message}');
    }
  }

  @override
  void onChange(MpvChanged change) {}

  @override
  void clear() => unawaited(_channel.invokeMethod<void>('clear'));
}

/// Shows the video at its place, with bars beside it.
class VideoPicture extends StatelessWidget {
  const VideoPicture({super.key, required this.texture, required this.picture, required this.shape});

  final ValueListenable<int?> texture;

  /// The size of the picture. Null while there is none.
  final ValueListenable<Size?> picture;
  final ValueListenable<PictureShape> shape;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Palette.background,
    child: ListenableBuilder(
      listenable: Listenable.merge([texture, picture, shape]),
      builder: (context, _) => switch ((texture.value, picture.value)) {
        (final int id, final Size size) => LayoutBuilder(
          builder: (context, constraints) => _place(
            Texture(textureId: id),
            // In points of the screen, so that nothing is drawn between two of them.
            pictureArea(
              picture: size,
              screen: constraints.biggest * MediaQuery.devicePixelRatioOf(context),
              shape: shape.value,
            ),
            density: MediaQuery.devicePixelRatioOf(context),
          ),
        ),
        _ => const SizedBox.expand(),
      },
    ),
  );

  /// The size of the texture is what mpv draws it in, so it is laid out in points of the screen and then made to fit.
  static Widget _place(Widget texture, Rect area, {required double density}) {
    final place = Rect.fromLTRB(
      area.left.roundToDouble(),
      area.top.roundToDouble(),
      area.right.roundToDouble(),
      area.bottom.roundToDouble(),
    );
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fromRect(
            rect: Rect.fromPoints(place.topLeft / density, place.bottomRight / density),
            child: FittedBox(
              fit: BoxFit.fill,
              child: SizedBox.fromSize(size: place.size, child: texture),
            ),
          ),
        ],
      ),
    );
  }
}
