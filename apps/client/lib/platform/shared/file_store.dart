import 'dart:convert';
import 'dart:io';

import 'package:core/core.dart';

/// Settings in one JSON file, replaced as a whole so a power cut cannot leave half of it.
class FileStore implements KeyValueStore {
  FileStore._(this._file, this._values, this._protect, this._writing);

  /// [protect] gets the folder and every file, new ones before anything is in them. For devices that several people have
  /// an account on, because the sign-ins are in there. With [writing] the file can be something that only this device
  /// understands. [onUnreadable] gets a file that is there but cannot be read, before anything takes its place.
  static Future<FileStore> open(
    Directory directory, {
    void Function(FileSystemEntity entity)? protect,
    Codec<String, List<int>> writing = utf8,
    void Function(File file, Object error)? onUnreadable,
  }) async {
    await directory.create(recursive: true);
    protect?.call(directory);
    final file = File('${directory.path}/settings.json');
    if (protect != null && await file.exists()) {
      protect(file);
    }
    return FileStore._(file, await _read(file, writing, onUnreadable), protect, writing);
  }

  final File _file;
  final Map<String, String> _values;
  final void Function(FileSystemEntity entity)? _protect;
  final Codec<String, List<int>> _writing;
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

  @override
  Future<void> flush() => _lastWrite.onError((_, _) {});

  Future<void> _save() {
    final content = jsonEncode(_values);
    // A failed write must not stop later ones.
    return _lastWrite = flush().then((_) async {
      final next = File('${_file.path}.new');
      if (_protect case final protect?) {
        protect(await next.create());
      }
      await next.writeAsBytes(_writing.encode(content), flush: true);
      await next.rename(_file.path);
    });
  }

  static Future<Map<String, String>> _read(
    File file,
    Codec<String, List<int>> writing,
    void Function(File file, Object error)? onUnreadable,
  ) async {
    try {
      final content = writing.decode(await file.readAsBytes());
      return (jsonDecode(content) as Map<String, Object?>).cast<String, String>().map(MapEntry.new);
    } on PathNotFoundException {
      return {};
    } on Object catch (error) {
      onUnreadable?.call(file, error);
      return {};
    }
  }
}
