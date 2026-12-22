import 'dart:math';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../ports.dart';
import '../preferences.dart';

/// How far subtitles were moved in time. The mistake is in the file, so it is still there the next evening.
class SubtitleShifts {
  SubtitleShifts(KeyValueStore store)
    : _shifts = Setting.json(
        store,
        'subtitle_shifts',
        initial: const {},
        read: (json) => json is Map<String, Object?>
            ? {
                for (final MapEntry(:key, :value) in json.entries)
                  if (value is int) key: value,
              }
            : null,
        write: (shifts) => shifts,
      );

  /// For how many files. The oldest are forgotten.
  static const limit = 50;

  /// In milliseconds, the latest last.
  final Setting<Map<String, int>> _shifts;

  Duration find(MediaSourceInfo source, MediaStream? track) =>
      Duration(milliseconds: _shifts.value[_keyOf(source, track)] ?? 0);

  void keep(MediaSourceInfo source, MediaStream? track, Duration shift) {
    if (track == null || shift == find(source, track)) {
      return;
    }

    final key = _keyOf(source, track);
    final others = {..._shifts.value}..remove(key);
    _shifts.value = {
      for (final MapEntry(:key, :value) in others.entries.skip(max(0, others.length + 1 - limit))) key: value,
      if (shift != Duration.zero) key: shift.inMilliseconds,
    };
  }

  /// With the name, because files put beside the video later change the numbers.
  static String _keyOf(MediaSourceInfo source, MediaStream? track) =>
      '${source.id} ${track?.index} ${track?.displayTitle ?? ''}';
}
