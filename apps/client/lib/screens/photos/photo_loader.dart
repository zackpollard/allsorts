import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/picture_keeper.dart';
import '../../constants.dart';

/// Gets pictures at the size of the screen. A few stay ready around the one shown.
class PhotoLoader {
  PhotoLoader(this._client, {required ImageProvider Function(Uri uri) pictureAt}) : _pictureAt = pictureAt;

  static const _screen = (width: 1920, height: 1080);
  static const _close = (width: 3840, height: 2160);

  final JellyfinClient _client;
  final ImageProvider Function(Uri uri) _pictureAt;
  final _keeper = PictureKeeper();

  /// What is at hand stays so when the server is found at another address.
  final _pictures = <(Artwork, int), ImageProvider>{};

  /// Null when the server has no picture of it.
  ImageProvider? getPicture(BaseItemDto item) => _provide(item, _screen);

  /// With more detail, for a part of the picture. Null when there is no more to see, or no telling yet.
  ImageProvider? getCloser(BaseItemDto item) {
    final size = getSize(item);
    if (size == null || size.width < _screen.width && size.height < _screen.height) {
      return null;
    }

    final picture = _provide(item, _close)!;
    _keeper.keep(picture);
    return picture;
  }

  /// Null until the picture is loaded.
  Size? getSize(BaseItemDto item) => switch (getPicture(item)) {
    null => null,
    final picture => _keeper.getSize(picture),
  };

  /// Returns what went wrong, or null when there is a picture to show.
  Future<PictureProblem?> load(BuildContext context, BaseItemDto item) async => switch (getPicture(item)) {
    null => PictureProblem.broken,
    final picture => await _keeper.load(context, picture, limit: pictureLimit),
  };

  /// Has everything at hand again once the app is seen again.
  void renew(BuildContext context) => _keeper.renew(context);

  /// Gives back every picture but those of [items].
  void keepOnly(Iterable<BaseItemDto> items) {
    final wanted = {for (final item in items) ?getPicture(item)};
    _keeper.keepOnly(wanted);
    _pictures.removeWhere((_, picture) => !wanted.contains(picture));
  }

  /// Four times as large as the others, so it goes as soon as nobody looks closely.
  void dropCloser(BaseItemDto item) {
    if (_provide(item, _close) case final ImageProvider picture) {
      _keeper.drop(picture);
    }
  }

  void dispose() => _keeper.dispose();

  ImageProvider? _provide(BaseItemDto item, ({int width, int height}) size) {
    final artwork = item.wide;
    return artwork == null
        ? null
        : _pictures[(artwork, size.width)] ??= _pictureAt(
            artwork.uriWithin(_client, width: size.width, height: size.height),
          );
  }
}
