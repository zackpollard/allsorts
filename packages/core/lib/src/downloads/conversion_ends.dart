import 'dart:async';
import 'dart:convert';

import 'package:jellyfin_api/jellyfin_api.dart';

import '../constants.dart';
import '../ports.dart';

/// Tells the server that nobody wants more of what it converts. Until it hears that it keeps all it has made, which can be
/// a whole film. So what it has not heard is told again, by the next app too.
class ConversionEnds {
  ConversionEnds({
    required DownloadFolder folder,
    required FileSource source,
    required Logger logger,
    required DateTime Function() now,
    required Duration Function(int tries) pause,
  }) : _folder = folder,
       _source = source,
       _logger = logger,
       _now = now,
       _pause = pause;

  /// What is still to be told, in the folder.
  static const fileName = 'untold$unfinishedEnding';

  final DownloadFolder _folder;
  final FileSource _source;
  final Logger _logger;
  final DateTime Function() _now;
  final Duration Function(int tries) _pause;

  /// The questions that say so, and since when each is due.
  final _untold = <({Uri uri, String authorization}), DateTime>{};
  Future<void> _saved = Future.value();

  /// Null until somebody asks for it.
  Future<void>? _recalled;
  Timer? _rest;
  int _tries = 0;

  /// Goes on with what the last app has left behind.
  Future<void> recall() async {
    if (_recalled == null) {
      await (_recalled = _read());
      await retry();
    }
  }

  Future<void> _read() async {
    try {
      final size = await _folder.getSize(fileName);
      if (size == null) {
        return;
      }

      final json = jsonDecode(utf8.decode(await _folder.read(fileName, 0, size))) as List<Object?>;
      for (final end in json.cast<Map<String, Object?>>()) {
        final question = (uri: Uri.parse(end['uri']! as String), authorization: end['authorization']! as String);
        _untold[question] = DateTime.parse(end['since']! as String);
      }
    } on Object catch (error) {
      _logger.debug('Nobody knows what the server was not told: $error');
    }
  }

  Future<void> tell(Uri uri, {required String authorization}) async {
    if (await _isHeard(uri, authorization)) {
      return;
    }

    await _recalled;
    _untold.putIfAbsent((uri: uri, authorization: authorization), _now);
    await _save();
    _wait();
  }

  Future<void> retry() async {
    _rest?.cancel();
    if (_untold.isEmpty) {
      return;
    }

    for (final MapEntry(key: end, value: since) in {..._untold}.entries) {
      if (_now().difference(since) > conversionKeptFor || await _isHeard(end.uri, end.authorization)) {
        _untold.remove(end);
      }
    }
    await _save();
    _wait();
  }

  Future<bool> _isHeard(Uri uri, String authorization) async {
    try {
      await _source.tell('DELETE', uri, authorization: authorization);
      return true;
    } on ServerUnreachable catch (error) {
      _logger.debug('The server was not told that a conversion is over: $error');
      return false;
    }
  }

  void _wait() {
    _rest?.cancel();
    _tries = _untold.isEmpty ? 0 : _tries + 1;
    if (_untold.isNotEmpty) {
      _rest = Timer(_pause(_tries), () => unawaited(retry()));
    }
  }

  Future<void> _save() => _saved = _saved.then((_) async {
    final json = [
      for (final MapEntry(key: (:uri, :authorization), value: since) in _untold.entries)
        {'uri': '$uri', 'authorization': authorization, 'since': since.toIso8601String()},
    ];
    try {
      await (json.isEmpty ? _folder.delete(fileName) : _folder.write(fileName, utf8.encode(jsonEncode(json))));
    } on Exception catch (error) {
      _logger.debug('What the server was not told is not written down: $error');
    }
  });
}
