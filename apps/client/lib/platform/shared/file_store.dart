import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';

/// Settings in one JSON file, replaced as a whole so a power cut cannot leave half of it.
class FileStore implements KeyValueStore {
  FileStore._(this._file, this._values);

  static Future<FileStore> open(Directory directory) async {
    await directory.create(recursive: true);
    final file = File('${directory.path}/settings.json');
    return FileStore._(file, await _read(file));
  }

  final File _file;
  final Map<String, String> _values;
  Future<void> _lastWrite = Future.value();

  @override
  String? read(String key) => _values[key];

  @override
  Future<void> write(String key, String? value) {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
    return _save();
  }

  @override
  Future<void> removeAll(String prefix) {
    _values.removeWhere((key, _) => key.startsWith(prefix));
    return _save();
  }

  Future<void> _save() {
    final content = jsonEncode(_values);
    // A failed write must not stop later ones.
    return _lastWrite = _lastWrite.onError((_, _) {}).then((_) async {
      final next = File('${_file.path}.new');
      await next.writeAsString(content, flush: true);
      await next.rename(_file.path);
    });
  }

  static Future<Map<String, String>> _read(File file) async {
    try {
      return (jsonDecode(await file.readAsString()) as Map<String, Object?>).cast<String, String>().map(MapEntry.new);
    } on Object {
      return {};
    }
  }
}
