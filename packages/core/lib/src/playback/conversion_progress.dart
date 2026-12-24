import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';

/// How far the server is with a video that it converts. It says so only while it works, and falls silent for good once
/// it has reached the end.
class ConversionProgress {
  ConversionProgress({required DateTime Function() now}) : _now = now;

  final DateTime Function() _now;
  Object? _place;
  ({double percent, Duration upTo, DateTime at})? _said;
  DateTime? _quietSince;

  /// Takes an answer of the server about a video of this [length] that has begun to play. [place] is another one for
  /// each video and after each jump, because the server may have begun anew there.
  void hear(TranscodingInfo? conversion, {required Object place, required Duration length}) {
    if (place != _place) {
      _place = place;
      _said = null;
      _quietSince = null;
    }
    // Now and then an answer is without it, which says nothing.
    if (conversion == null) {
      return;
    }

    final at = _now();
    if (conversion.completionPercentage case final double percent) {
      _quietSince = at;
      _said = (percent: percent, upTo: length * (percent / 100), at: at);
      return;
    }
    if (at.difference(_quietSince ??= at).abs() >= conversionSilence) {
      _said = (percent: 100, upTo: length, at: at);
    }
  }

  /// Null when nobody knows.
  double? get percent => _isRecent ? _said?.percent : null;

  /// Up to where the video is ready. A slow server goes on about as fast as the video plays.
  Duration? get made => switch (_said) {
    final said? when _isRecent => said.upTo + _now().difference(said.at),
    _ => null,
  };

  bool get _isRecent => switch (_said?.at) {
    final at? => _now().difference(at).abs() <= conversionMemory,
    null => false,
  };
}
