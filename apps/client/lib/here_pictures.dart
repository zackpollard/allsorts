import 'dart:typed_data';

import 'package:jellyfin_api/jellyfin_api.dart';

import 'platform/platform.dart';

/// Pictures from servers, and without one those that came along with a title. They are of one size only, so with the
/// server there each comes in the size it is shown in.
class HerePictures implements PictureStore {
  const HerePictures(
    this._pictures, {
    required Future<Uint8List?> Function(Uri uri) read,
    required bool Function() isAway,
  }) : _read = read,
       _isAway = isAway;

  final PictureStore _pictures;

  /// Null for what is not here.
  final Future<Uint8List?> Function(Uri uri) _read;
  final bool Function() _isAway;

  @override
  Future<Uint8List> load(Uri uri, {required String serverId, bool isOutside = false, bool isKept = true}) async {
    if (_isAway()) {
      if (await _read(uri) case final Uint8List picture) {
        return picture;
      }
    }
    try {
      return await _pictures.load(uri, serverId: serverId, isOutside: isOutside, isKept: isKept);
    } on ServerUnreachable {
      return await _read(uri) ?? (throw const ServerUnreachable('Not here either'));
    }
  }

  @override
  Future<bool> drop(Uri uri, {required String serverId}) => _pictures.drop(uri, serverId: serverId);

  @override
  Future<void> removeServer(String serverId) => _pictures.removeServer(serverId);
}
