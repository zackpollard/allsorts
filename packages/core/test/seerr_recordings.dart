import 'dart:convert';
import 'dart:io';

import 'package:jellyfin_api/jellyfin_api.dart';

/// What a real Seerr answered, shortened: `titles`, `lists`, `people` and `requests`.
Map<String, Object?> _read(String group) =>
    jsonDecode(File('test/seerr/$group.json').readAsStringSync()) as Map<String, Object?>;

/// By name, from whichever file has it.
final Map<String, Map<String, Object?>> _recordings = {
  for (final group in const ['titles', 'lists', 'people', 'requests'])
    for (final MapEntry(:key, :value) in _read(group).entries) key: value! as Map<String, Object?>,
};

/// The whole answer, with its status.
ApiResponse recorded(String name) => ApiResponse(_recordings[name]!['status']! as int, _recordings[name]!['answer']);

/// Only what it says.
Map<String, Object?> recordedBody(String name) => _recordings[name]!['answer']! as Map<String, Object?>;
