import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

/// Gets pictures at the size of the screen. A few stay ready around the one shown, and the rest is given
/// back at once: one picture takes 8 MB of a TV's memory.
class PhotoLoader {
  PhotoLoader(this._client);

  static const _screen = (width: 1920, height: 1080);
  static const _close = (width: 3840, height: 2160);

  final JellyfinClient _client;
  final _kept = <ImageProvider>{};
  final _sizes = <ImageProvider, Size>{};

  /// Null when the server has no picture of it.
  ImageProvider? getPicture(BaseItemDto item) => _provide(item, _screen);

  /// With more detail, for a part of the picture. Null when there is no more to see, or no telling yet.
  ImageProvider? getCloser(BaseItemDto item) {
    final size = getSize(item);
    if (size == null || size.width < _screen.width && size.height < _screen.height) {
      return null;
    }

    final picture = _provide(item, _close)!;
    _kept.add(picture);
    return picture;
  }

  /// Null until the picture is loaded.
  Size? getSize(BaseItemDto item) => _sizes[getPicture(item)];

  /// Returns whether there is a picture to show.
  Future<bool> load(BuildContext context, BaseItemDto item) async {
    final picture = getPicture(item);
    if (picture == null) {
      return false;
    }

    _kept.add(picture);
    var isLoaded = true;
    await precacheImage(picture, context, onError: (_, _) => isLoaded = false);
    if (isLoaded && _kept.contains(picture)) {
      _measure(picture);
    }
    return isLoaded;
  }

  /// Gives back every picture but those of [items].
  void keepOnly(Iterable<BaseItemDto> items) {
    final wanted = {for (final item in items) ?getPicture(item)};
    for (final picture in _kept.difference(wanted)) {
      _drop(picture);
    }
  }

  /// Four times as large as the others, so it goes as soon as nobody looks closely.
  void dropCloser(BaseItemDto item) {
    if (_provide(item, _close) case final ImageProvider picture) {
      _drop(picture);
    }
  }

  void dispose() => [..._kept].forEach(_drop);

  void _drop(ImageProvider picture) {
    _kept.remove(picture);
    _sizes.remove(picture);
    PaintingBinding.instance.imageCache.evict(picture);
  }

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

  ImageProvider? _provide(BaseItemDto item, ({int width, int height}) size) {
    final artwork = item.wide;
    return artwork == null
        ? null
        : NetworkImage('${artwork.uriWithin(_client, width: size.width, height: size.height)}');
  }
}
