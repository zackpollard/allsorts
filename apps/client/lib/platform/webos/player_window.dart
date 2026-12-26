import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/services.dart';

import '../../constants.dart';

/// The window behind the app that an LG TV shows films in. It makes one when it is asked to, and the engine of LG does that
/// (`webos/exported_windows`, as LG's video_player uses it). It stays for as long as somebody can see the app: a TV can freeze
/// when it goes before the film in it.
class FilmWindow {
  FilmWindow({required Logger logger}) : _logger = logger;

  static const _channel = MethodChannel('webos/exported_windows');

  final Logger _logger;
  String? _name;
  bool _isStale = false;

  /// While the TV makes one, so that nobody has it make a second one.
  Future<String>? _making;

  /// The app is out of sight, and what its windows are worth afterwards is up to the TV.
  void onHidden() => _isStale = true;

  /// The name of the window. The last one is given back where it [isFree] of films. Empty when the TV makes none.
  Future<String> open({required bool isFree}) async {
    final last = _name;
    if (last != null && !_isStale) {
      return last;
    }

    return _making ??= _make(last, isFree: isFree).whenComplete(() => _making = null);
  }

  Future<String> _make(String? last, {required bool isFree}) async {
    _isStale = false;
    final name = await _ask<String>('create', const <String, Object?>{});
    if (last != null && isFree) {
      await _ask<void>('dispose', {'windowId': last});
    }
    return (_name = name) ?? '';
  }

  /// Shows the [part] of the picture in that [place] of the app, both in pixels.
  Future<void> show(Rect part, {required Rect place}) =>
      _ask('resize', {'windowId': _name, 'srcRect': _toList(part), 'dstRect': _toList(place)});

  static List<int> _toList(Rect rect) => [rect.left.round(), rect.top.round(), rect.width.round(), rect.height.round()];

  Future<T?> _ask<T>(String what, Map<String, Object?> how) async {
    final watch = Stopwatch()..start();
    try {
      final answer = await _channel.invokeMethod<T>(what, how).timeout(filmCallLimit);
      _logger.debug('The window for films: $what $how took ${watch.elapsedMilliseconds} ms');
      return answer;
    } on Exception catch (error) {
      _logger.error('The window for films: $what $how', error);
      return null;
    }
  }
}
