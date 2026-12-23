import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../platform/platform.dart';

/// A picture from the server, wherever that is by now. Its address has to change whenever the picture does.
class StoredPicture extends ImageProvider<StoredPicture> {
  const StoredPicture(
    this.uri, {
    required this.serverId,
    this.isOutside = false,
    this.isKept = true,
    required PictureStore store,
  }) : _store = store;

  final Uri uri;
  final String serverId;

  /// Whether it is of a title that is not on the server. It may still be on the same host.
  final bool isOutside;

  /// Whether it stays on this device, which is for those that are seen again and again.
  final bool isKept;
  final PictureStore _store;

  @override
  Future<StoredPicture> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(StoredPicture key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _open(decode), scale: 1, debugLabel: '$uri');

  Future<Codec> _open(ImageDecoderCallback decode) async {
    try {
      return await _load(decode);
    } on Object {
      // Else the failure would be kept as if it were the picture.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  Future<Uint8List> _fetch() => _store.load(uri, serverId: serverId, isOutside: isOutside, isKept: isKept);

  Future<Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await _fetch();
    try {
      return await decode(await ImmutableBuffer.fromUint8List(bytes));
    } on Exception {
      // The one on the disk may be damaged. One that came just now fails in the same way again.
      if (!await _store.drop(uri, serverId: serverId)) {
        rethrow;
      }

      return decode(await ImmutableBuffer.fromUint8List(await _fetch()));
    }
  }

  @override
  bool operator ==(Object other) => other is StoredPicture && other.uri == uri && other.serverId == serverId;

  @override
  int get hashCode => Object.hash(uri, serverId);

  @override
  String toString() => 'StoredPicture($uri)';
}
