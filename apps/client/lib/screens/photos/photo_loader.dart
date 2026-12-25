import 'dart:math';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../components/picture_keeper.dart';
import '../../constants.dart';

/// What a picture has to fit into, in pixels.
typedef PhotoBox = ({int width, int height});

/// Gets pictures at the size of the screen. A few stay ready around the one shown.
class PhotoLoader {
  PhotoLoader(this._client, {required ImageProvider Function(Uri uri) pictureAt}) : _pictureAt = pictureAt;

  /// How much larger a picture is asked for, to look at closely.
  static const _closer = 2;

  /// More than this is too much for the memory of a phone, and for some of its screens.
  static const _most = 4096;

  final JellyfinClient _client;
  final ImageProvider Function(Uri uri) _pictureAt;
  final _keeper = PictureKeeper();

  /// What is at hand stays so when the server is found at another address.
  final _pictures = <(Artwork, PhotoBox), ImageProvider>{};
  PhotoBox _screen = usual;

  /// Of a TV, and of a window on a computer.
  static const PhotoBox usual = (width: 1920, height: 1080);

  PhotoBox get _close => (width: min(_most, _screen.width * _closer), height: min(_most, _screen.height * _closer));

  /// For a screen of another size, such as that of a phone, or of one that was turned. Returns whether that changes
  /// anything.
  bool fit(PhotoBox screen) {
    final isOther = screen != _screen;
    _screen = screen;
    return isOther;
  }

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

  ImageProvider? _provide(BaseItemDto item, PhotoBox size) {
    final artwork = item.wide;
    return artwork == null
        ? null
        : _pictures[(artwork, size)] ??= _pictureAt(artwork.uriWithin(_client, width: size.width, height: size.height));
  }
}
