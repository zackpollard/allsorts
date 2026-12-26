import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../library/item_facts.dart';
import 'custom_quality.dart';
import 'device_profile.dart';

/// What the server does not convert as fast as it is watched. Known until the app is closed or somebody asks for it once
/// more, because the server may have had something else to do.
class SlowCodecs {
  /// How many points a second were too many, by codec.
  final _tooMany = <String, double>{};

  void note(String codec, MediaSourceInfo file, {required CustomQuality custom}) {
    final points = _countPoints(file, custom);
    _tooMany[codec] = min(points, _tooMany[codec] ?? points);
  }

  bool isTooSlow(String codec, MediaSourceInfo file, {required CustomQuality custom}) =>
      _countPoints(file, custom) >= (_tooMany[codec] ?? double.infinity);

  /// Whether any codec was too much for as many points as [custom] leaves of [file].
  bool isAnyTooSlow(MediaSourceInfo file, {required CustomQuality custom}) =>
      _tooMany.keys.any((codec) => isTooSlow(codec, file, custom: custom));

  void forget(String? codec) => _tooMany.remove(codec);

  static double _countPoints(MediaSourceInfo file, CustomQuality custom) {
    final MediaStream(:width, :height, :referenceFrameRate) = file.videoStream ?? const MediaStream({});
    final (across, down) = (width ?? _usual.width, height ?? _usual.height);
    final most = custom.width;
    final share = most == null ? 1.0 : min(1.0, most / max(across, down));
    return across * down * share * share * (referenceFrameRate ?? _usualRate);
  }

  static const ScreenSize _usual = (width: 1920, height: 1080);
  static const _usualRate = 25;
}
