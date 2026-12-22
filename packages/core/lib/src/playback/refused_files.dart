import 'package:jellyfin_api/jellyfin_api.dart';

import '../ports.dart';
import '../preferences.dart';
import 'planner.dart';

/// Files that this device was meant to play and then did not know, and how far the server had to help. Remembered
/// until the device gets new [software], so that nobody waits for the same failure every evening.
class RefusedFiles {
  RefusedFiles(KeyValueStore store, {String software = ''})
    : _files = Setting.json(
        store,
        'refused_files',
        initial: const {},
        read: (json) => _read(json, software),
        write: (files) => {
          'software': software,
          'files': {for (final MapEntry(:key, :value) in files.entries) key: value.name},
        },
      );

  static const _limit = 50;

  /// The newest last.
  final Setting<Map<String, Delivery>> _files;

  /// Null for a file that nothing is known about.
  Delivery? find(MediaSourceInfo? source) => source == null ? null : _files.value[_keyOf(source)];

  void learn(MediaSourceInfo source, Delivery delivery) {
    final others = {..._files.value}..remove(_keyOf(source));
    final surplus = others.length + 1 - _limit;
    _files.value = {...Map.fromEntries(others.entries.skip(surplus > 0 ? surplus : 0)), _keyOf(source): delivery};
  }

  void forget(MediaSourceInfo source) {
    if (find(source) != null) {
      _files.value = {..._files.value}..remove(_keyOf(source));
    }
  }

  /// A better copy of a film keeps its ID.
  static String _keyOf(MediaSourceInfo source) => '${source.id} ${source.size}';

  static Map<String, Delivery>? _read(Object? json, String software) => switch (json) {
    {'software': final String of, 'files': final Map<String, Object?> files} when of == software => {
      for (final MapEntry(:key, :value) in files.entries) key: ?Delivery.values.asNameMap()[value],
    },
    _ => null,
  };
}
