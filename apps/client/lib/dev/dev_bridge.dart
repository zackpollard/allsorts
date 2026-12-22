import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app.dart';
import '../logger.dart';

/// Lets a developer's PC press keys, take screenshots and read the log.
/// Only in builds made with `--dart-define=DEV_BRIDGE`, see `tool/device/bridge.py`.
class DevBridge {
  DevBridge(this._base, this._logger);

  static const _retryDelay = Duration(seconds: 3);
  static const _keys = {
    'up': LogicalKeyboardKey.arrowUp,
    'down': LogicalKeyboardKey.arrowDown,
    'left': LogicalKeyboardKey.arrowLeft,
    'right': LogicalKeyboardKey.arrowRight,
    'select': LogicalKeyboardKey.select,
    'playpause': LogicalKeyboardKey.mediaPlayPause,
    'play': LogicalKeyboardKey.mediaPlay,
    'pause': LogicalKeyboardKey.mediaPause,
    'stop': LogicalKeyboardKey.mediaStop,
    'forward': LogicalKeyboardKey.mediaFastForward,
    'rewind': LogicalKeyboardKey.mediaRewind,
    'next': LogicalKeyboardKey.mediaTrackNext,
    'previous': LogicalKeyboardKey.mediaTrackPrevious,
    'channelup': LogicalKeyboardKey.channelUp,
    'channeldown': LogicalKeyboardKey.channelDown,
  };

  final Uri _base;
  final ClientLogger _logger;
  final HttpClient _client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  final _frames = <FrameTiming>[];

  void start() {
    _logger.sink = (line) => unawaited(_post('/log', 'text/plain; charset=utf-8', utf8.encode(line)));
    SchedulerBinding.instance.addTimingsCallback(_frames.addAll);
    unawaited(_follow());
  }

  Future<void> _follow() async {
    while (true) {
      try {
        final response = await (await _client.getUrl(_base.resolve('/next'))).close();
        final body = await response.transform(utf8.decoder).join();
        if (response.statusCode == HttpStatus.ok) {
          final command = jsonDecode(body) as Map<String, Object?>;
          final result = await _try(command['name']! as String, command['value'] as String? ?? '');
          await _post('/done/${command['id']}', 'application/json', utf8.encode(jsonEncode(result)));
        }
      } on IOException {
        await Future<void>.delayed(_retryDelay);
      }
    }
  }

  /// A wrong command must not end the connection.
  Future<Map<String, Object?>> _try(String name, String value) async {
    try {
      return await _run(name, value);
    } on Object catch (error) {
      return {'error': '$error'};
    }
  }

  Future<Map<String, Object?>> _run(String name, String value) async {
    switch (name) {
      case 'key' when value == 'back':
        _goBack();
      case 'key':
        _press(_find(value));
      case 'hold':
        final [key, count] = value.split(' ');
        await _hold(_find(key), int.parse(count));
      case 'type':
        for (final character in value.split('')) {
          _press(LogicalKeyboardKey(character.codeUnitAt(0)), character: character);
        }
      case 'shot':
        await _screenshot(value);
      case 'frames':
        return _summarizeFrames();
      case 'info':
        break;
    }
    return {
      'memoryMb': ProcessInfo.currentRss >> 20,
      'focus': '${FocusManager.instance.primaryFocus?.context?.widget}',
      'state': WidgetsBinding.instance.lifecycleState?.name,
    };
  }

  LogicalKeyboardKey _find(String key) => _keys[key] ?? (throw ArgumentError.value(key, 'key', 'Not on the remote'));

  /// The same message the TV sends for its Back key.
  void _goBack() => ServicesBinding.instance.channelBuffers.push(
    SystemChannels.navigation.name,
    SystemChannels.navigation.codec.encodeMethodCall(const MethodCall('popRoute')),
    (_) {},
  );

  void _press(LogicalKeyboardKey key, {String? character}) {
    _send(KeyDownEvent(physicalKey: _physical(key), logicalKey: key, character: character, timeStamp: Duration.zero));
    _send(KeyUpEvent(physicalKey: _physical(key), logicalKey: key, timeStamp: Duration.zero));
  }

  /// As if held down, at the rate a remote repeats.
  Future<void> _hold(LogicalKeyboardKey key, int count) async {
    final physical = _physical(key);
    _frames.clear();
    _send(KeyDownEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero));
    for (var i = 0; i < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      _send(KeyRepeatEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero));
    }
    _send(KeyUpEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero));
  }

  PhysicalKeyboardKey _physical(LogicalKeyboardKey key) => PhysicalKeyboardKey(key.keyId);

  void _send(KeyEvent event) {
    HardwareKeyboard.instance.handleKeyEvent(event);
    // ignore: deprecated_member_use
    ServicesBinding.instance.keyEventManager.keyMessageHandler?.call(KeyMessage([event], null));
  }

  Map<String, Object?> _summarizeFrames() {
    final frames = [..._frames];
    _frames.clear();
    if (frames.length < 2) {
      return {'frames': frames.length};
    }

    double ms(Duration duration) => duration.inMicroseconds / 1000;
    String at(List<double> sorted, double q) => sorted[((sorted.length - 1) * q).round()].toStringAsFixed(1);
    final starts = [for (final frame in frames) frame.timestampInMicroseconds(ui.FramePhase.vsyncStart) / 1000];
    final gaps = [for (var i = 1; i < starts.length; i++) starts[i] - starts[i - 1]].where((gap) => gap < 500).toList()
      ..sort();
    final build = [for (final frame in frames) ms(frame.buildDuration)]..sort();
    final raster = [for (final frame in frames) ms(frame.rasterDuration)]..sort();
    return {
      'frames': frames.length,
      'gap50': at(gaps, .5),
      'gap95': at(gaps, .95),
      'gap99': at(gaps, .99),
      'build95': at(build, .95),
      'raster95': at(raster, .95),
      // Beyond three frames the screen was at rest between two movements.
      'dropped': gaps.where((gap) => gap > gaps.first * 1.5 && gap < gaps.first * 3.5).length,
    };
  }

  Future<void> _screenshot(String name) async {
    final boundary = rootBoundary.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) {
      return;
    }

    final image = await boundary.toImage(pixelRatio: 1.6);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await _post('/screenshot/$name', 'image/png', png!.buffer.asUint8List());
  }

  Future<void> _post(String path, String type, List<int> body) async {
    try {
      final request = await _client.postUrl(_base.resolve(path));
      request.headers.set(HttpHeaders.contentTypeHeader, type);
      request.contentLength = body.length;
      request.add(body);
      await (await request.close()).drain<void>();
    } on IOException catch (error) {
      debugPrint('Bridge unreachable: $error');
    }
  }
}
