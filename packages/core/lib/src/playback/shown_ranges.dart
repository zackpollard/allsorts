import 'package:jellyfin_api/jellyfin_api.dart';

import '../ports.dart';
import '../preferences.dart';

typedef _Seen = ({Set<String> bright, Map<String, Set<String>> pale});

/// Which videos in HDR this device takes but shows without it, which looks pale.
///
/// No device says so about itself: a TV can show HDR in one codec and not in another. So it is looked at while
/// the first one plays, and remembered until the device gets new [software], which may have learnt it.
class ShownRanges {
  ShownRanges(KeyValueStore store, {String software = ''})
    : _seen = Setting.json(
        store,
        'shown_ranges',
        initial: (bright: const {}, pale: const {}),
        read: (json) => _read(json, software),
        write: (seen) => {
          'software': software,
          'bright': [...seen.bright],
          'pale': {
            for (final MapEntry(:key, :value) in seen.pale.entries) key: [...value],
          },
        },
      );

  /// A single one can be a file that is labelled wrongly.
  static const _enough = 2;

  final Setting<_Seen> _seen;

  /// Whether to have [source] converted, instead of playing it as it is.
  bool isPale(MediaSourceInfo? source) {
    final kind = _kindOf(source);
    final pale = _seen.value.pale[kind] ?? const {};
    return pale.contains(source?.id) || (pale.length >= _enough && !_seen.value.bright.contains(kind));
  }

  void learn(MediaSourceInfo source, {required bool isBright}) {
    final kind = _kindOf(source);
    if (kind == null) {
      return;
    }

    final (:bright, :pale) = _seen.value;
    _seen.value = isBright
        ? (bright: {...bright, kind}, pale: pale)
        : (
            bright: bright,
            pale: {
              ...pale,
              kind: {...?pale[kind], source.id!},
            },
          );
  }

  /// Null for a video without HDR.
  static String? _kindOf(MediaSourceInfo? source) {
    final video = source?.mediaStreams.where((stream) => stream.type == MediaStreamType.video).firstOrNull;
    return video?.videoRange == VideoRange.hdr ? '${video!.codec} ${video.videoRangeType?.value}' : null;
  }

  static bool isHdr(MediaSourceInfo? source) => _kindOf(source) != null;

  static _Seen? _read(Object? json, String software) => switch (json) {
    {'software': final String of, 'bright': final List<Object?> bright, 'pale': final Map<String, Object?> pale}
        when of == software =>
      (
        bright: {...bright.whereType<String>()},
        pale: {
          for (final MapEntry(:key, :value) in pale.entries)
            if (value is List<Object?>) key: {...value.whereType<String>()},
        },
      ),
    _ => null,
  };
}
