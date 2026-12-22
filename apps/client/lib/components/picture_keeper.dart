import 'package:flutter/widgets.dart';

/// Keeps a few large pictures ready, and gives the rest back at once: one that fills the screen takes
/// 8 MB of a TV's memory.
class PictureKeeper {
  final _kept = <ImageProvider>{};
  final _sizes = <ImageProvider, Size>{};

  /// Null until the picture is loaded.
  Size? getSize(ImageProvider picture) => _sizes[picture];

  /// Sees to it that [picture] is given back in the end.
  void keep(ImageProvider picture) => _kept.add(picture);

  /// Returns whether there is something to show.
  Future<bool> load(BuildContext context, ImageProvider picture) async {
    keep(picture);
    var isLoaded = true;
    await precacheImage(picture, context, onError: (_, _) => isLoaded = false);
    if (isLoaded && _kept.contains(picture)) {
      _measure(picture);
    }
    return isLoaded;
  }

  /// Gives back every picture but the [wanted] ones.
  void keepOnly(Set<ImageProvider> wanted) => _kept.difference(wanted).forEach(drop);

  void drop(ImageProvider picture) {
    _kept.remove(picture);
    _sizes.remove(picture);
    PaintingBinding.instance.imageCache.evict(picture);
  }

  void dispose() => keepOnly(const {});

  /// It was just loaded, so the answer comes at once.
  void _measure(ImageProvider picture) {
    final stream = picture.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener((info, _) {
      _sizes[picture] = Size(info.image.width.toDouble(), info.image.height.toDouble());
      info.dispose();
      stream.removeListener(listener);
    }, onError: (_, _) {});
    stream.addListener(listener);
  }
}
