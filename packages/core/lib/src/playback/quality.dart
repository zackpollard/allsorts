import 'package:jellyfin_api/jellyfin_api.dart';

import 'custom_quality.dart';

/// How much a video or a song may take, by choice of whoever watches or listens.
class Quality {
  /// No more than [most] bits per second.
  const Quality.upTo(int most) : _most = most, custom = null, isAutomatic = false;

  /// Fixed as well, but with a codec and a size of its own.
  const Quality.custom(CustomQuality this.custom) : _most = null, isAutomatic = false;

  const Quality._({required this.isAutomatic}) : _most = null, custom = null;

  /// As much as there is and this device can play.
  static const best = Quality._(isAutomatic: false);

  /// As much as the line carries, which is judged by what comes in while something plays.
  static const automatic = Quality._(isAutomatic: true);

  /// How they are written down that are not a number.
  static const _best = 'none';
  static const _automatic = 'automatic';

  /// What [write] made. Null for anything else.
  static Quality? read(String text) => switch (text) {
    _best => best,
    _automatic => automatic,
    _ => switch ((int.tryParse(text), CustomQuality.read(text))) {
      (final int most, _) => Quality.upTo(most),
      (_, final CustomQuality custom) => Quality.custom(custom),
      _ => null,
    },
  };

  final int? _most;
  final CustomQuality? custom;
  final bool isAutomatic;

  int? get most => custom == null ? _most : custom!.most;

  /// Whether [file] is no more than that as it is. What nobody knows of it is too much.
  bool isMetBy(MediaSourceInfo file) {
    final (custom, most, bitrate) = (this.custom, _most, file.bitrate);
    return custom?.isMetBy(file) ?? (most == null || (bitrate != null && bitrate <= most));
  }

  String write() => isAutomatic ? _automatic : custom?.write() ?? '${_most ?? _best}';

  @override
  bool operator ==(Object other) =>
      other is Quality && other._most == _most && other.custom == custom && other.isAutomatic == isAutomatic;

  @override
  int get hashCode => Object.hash(_most, custom, isAutomatic);

  @override
  String toString() => write();
}
