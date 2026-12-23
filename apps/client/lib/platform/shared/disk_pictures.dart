import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../../constants.dart';
import '../platform.dart';

/// Pictures in a folder of their own, so that they are there at once the next time the app starts. The ones nobody has
/// looked at for longest make way when there are too many.
class DiskPictures implements PictureStore {
  DiskPictures(
    this._folder, {
    required HttpClient http,
    required DateTime Function() now,
    required KnownAddresses? Function(String serverId) addressesOf,
    this.limit = 200 << 20,
    this.tidyDelay = _tidyDelay,
    Duration patience = pictureLimit,
  }) : _patience = patience,
       _http = http,
       _now = now,
       _addressesOf = addressesOf;

  /// After starting there are more important things to do.
  static const _tidyDelay = Duration(seconds: 30);

  /// A picture looked at every day need not be marked each time, which would wear the memory out.
  static const _markInterval = Duration(days: 1);

  final Directory _folder;
  final HttpClient _http;
  final Duration _patience;
  final DateTime Function() _now;
  final KnownAddresses? Function(String serverId) _addressesOf;

  /// How many bytes there may be.
  final int limit;
  final Duration tidyDelay;

  /// Bytes that came since the folder was last looked over. Null before the first picture, because nobody knows how
  /// much is there from before.
  int? _added;

  /// How often the pictures of each server were removed. What was asked for before that comes too late to be kept.
  final _removals = <String, int>{};

  /// What goes on after a picture was handed out.
  Future<void> _rest = Future.value();

  @visibleForTesting
  Future<void> get rest => _rest;

  /// A tenth stays free for what comes until the folder is looked over again.
  int get _room => limit ~/ 10;

  @override
  Future<Uint8List> load(Uri uri, {required String serverId, bool isOutside = false, bool isKept = true}) async {
    Future<Uint8List> fetch() => (isOutside ? null : _addressesOf(serverId))?.fetch(uri, _fetch) ?? _fetch(uri);
    if (!isKept) {
      return fetch();
    }

    final file = _fileOf(uri, serverId);
    final removals = _removals[serverId];
    final known = await _read(file);
    if (known != null) {
      return known;
    }

    final bytes = await fetch();
    bool isWanted() => _removals[serverId] == removals;
    if (bytes.isNotEmpty && isWanted()) {
      _later(_write(file, bytes, isWanted: isWanted));
    }
    return bytes;
  }

  @override
  Future<bool> drop(Uri uri, {required String serverId}) async {
    try {
      await _fileOf(uri, serverId).delete();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  @override
  Future<void> removeServer(String serverId) async {
    _removals.update(serverId, (count) => count + 1, ifAbsent: () => 1);
    await _removeFolder(_folderOf(serverId));
  }

  static Future<void> _removeFolder(Directory folder) async {
    try {
      await folder.delete(recursive: true);
    } on FileSystemException {
      // There were none.
    }
  }

  Directory _folderOf(String serverId) => Directory('${_folder.path}/${_nameOf(serverId)}');

  /// A server keeps its pictures when it moves to another address.
  File _fileOf(Uri uri, String serverId) =>
      File('${_folderOf(serverId).path}/${_nameOf(uri.replace(scheme: '', host: '', port: 0).toString())}');

  /// Without what they return, which would be kept for as long as the app runs.
  void _later(Future<void> work) => _rest = Future.wait([_rest, work]).then((_) {});

  Future<Uint8List?> _read(File file) async {
    try {
      final bytes = await file.readAsBytes();
      // The power may have gone before the rest of it was written.
      if (bytes.isEmpty) {
        return null;
      }

      _later(_mark(file));
      return bytes;
    } on FileSystemException {
      return null;
    }
  }

  Future<Uint8List> _fetch(Uri uri) async {
    try {
      final request = await _http.getUrl(uri);
      final silence = Timer(_patience, request.abort);
      final response = await request.close().whenComplete(silence.cancel);
      final bytes = BytesBuilder(copy: false);
      // Not a limit for all of it, because a large one takes long on a slow line.
      await response.timeout(_patience).forEach(bytes.add);
      if (response.statusCode == HttpStatus.ok) {
        return bytes.takeBytes();
      }

      throw ApiException.fromStatus(response.statusCode, uri.path) is ServerUnreachable
          ? ServerUnreachable('${response.statusCode} for a picture')
          : NetworkImageLoadException(statusCode: response.statusCode, uri: uri);
    } on IOException catch (error) {
      throw ServerUnreachable('$error');
    } on TimeoutException {
      throw const ServerUnreachable('The rest of a picture never came');
    }
  }

  Future<void> _write(File file, Uint8List bytes, {required bool Function() isWanted}) async {
    try {
      final next = File('${file.path}.new');
      await next.create(recursive: true);
      await next.writeAsBytes(bytes);
      await next.setLastModified(_now());
      await next.rename(file.path);
    } on FileSystemException {
      // A full disk only means that the picture has to come from the server again.
      return;
    }

    if (!isWanted()) {
      // It got into the way of removing the others.
      return _removeFolder(file.parent);
    }

    final added = _added;
    _added = (added ?? 0) + bytes.length;
    if (added == null || _added! >= _room) {
      _added = 0;
      await Future<void>.delayed(tidyDelay);
      final (path, most) = (_folder.path, limit - _room);
      await Isolate.run(() => _tidy(path, most));
    }
  }

  Future<void> _mark(File file) async {
    try {
      final now = _now();
      if (now.difference(await file.lastModified()).abs() > _markInterval) {
        await file.setLastModified(now);
      }
    } on FileSystemException {
      // It just made way for others.
    }
  }

  /// Looks at every file, so it runs away from the UI thread.
  static void _tidy(String path, int most) {
    try {
      final files = [
        for (final entry in Directory(path).listSync(recursive: true))
          if (entry is File) (file: entry, facts: entry.statSync()),
      ]..sort((a, b) => a.facts.modified.compareTo(b.facts.modified));
      var size = files.fold(0, (sum, entry) => sum + entry.facts.size);
      for (final (:file, :facts) in files) {
        if (size <= most) {
          return;
        }

        file.deleteSync();
        size -= facts.size;
      }
    } on FileSystemException {
      // Someone signed out meanwhile. There is a next time.
    }
  }

  /// A name any disk takes, the same each time for the same [text]. Two sums make it wide enough for no two pictures to
  /// share one.
  static String _nameOf(String text) {
    var (a, b) = (0xcbf29ce484222325, 0x84222325cbf29ce4);
    for (final byte in utf8.encode(text)) {
      a = (a ^ byte) * 0x100000001b3;
      b = (b + byte) * 0x5851f42d4c957f2d;
      b ^= b >>> 29;
    }
    return [
      for (final sum in [a, b])
        for (final half in [sum >>> 32, sum & 0xffffffff]) half.toRadixString(16).padLeft(8, '0'),
    ].join();
  }
}
