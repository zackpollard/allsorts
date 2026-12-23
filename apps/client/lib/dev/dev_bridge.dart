import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../components/card_row.dart';
import '../input/front_screen.dart';
import '../logger.dart';
import '../scope.dart';
import '../screens/open_item.dart';
import 'app_launch.dart';
import 'screen_reader.dart';
import 'timing.dart';

/// Lets a developer's PC press keys, take screenshots, read the log and take times.
/// Only in builds made with `--dart-define=DEV_BRIDGE`, see `tool/device/bridge.py`.
class DevBridge {
  DevBridge(this._base, this._logger);

  static const _retryDelay = Duration(seconds: 3);

  /// Long enough for the answer to a command to get there first.
  static const _leaveDelay = Duration(milliseconds: 500);

  /// Some minutes of a moving screen.
  static const _mostFrames = 20000;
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

  /// What the last command did on the screen, or else the start of the app.
  late Run _last;
  late final Future<Map<String, Object>> _opening;

  /// With the run that began with the app. Without [launch], the device is asked when that was.
  void start(Run opening, {Map<LaunchPoint, int>? launch}) {
    _last = opening;
    _logger.sink = (line) => unawaited(_post('/log', 'text/plain; charset=utf-8', utf8.encode(line)));
    SchedulerBinding.instance.addTimingsCallback(_onFrames);
    _opening = _timeOpening(opening, launch);
    unawaited(_follow());
  }

  void _onFrames(List<FrameTiming> frames) {
    _frames.addAll(frames);
    if (_frames.length > _mostFrames) {
      _frames.removeRange(0, _frames.length - _mostFrames);
    }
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
      case 'open':
        await _open(value);
      case 'go':
        _go(Place.values.byName(value));
      case 'times':
        return _timePress();
      case 'opening':
        return _opening;
      case 'leave':
        Timer(_leaveDelay, () => unawaited(ServicesScope.of(_front).platform.exit()));
      case 'shot':
        await _screenshot(value);
      case 'frames':
        return _summarizeFrames();
      case 'texts':
        return {'texts': readTexts(rootBoundary.currentContext!)};
      case 'read':
        return {'text': File(value).readAsStringSync()};
      case 'signin':
        await _signIn(jsonDecode(value) as Map<String, Object?>);
      case 'info':
        break;
    }
    return {
      'memoryMb': ProcessInfo.currentRss >> 20,
      'focus': '${FocusManager.instance.primaryFocus?.context?.widget}',
      'state': WidgetsBinding.instance.lifecycleState?.name,
      // Behind another app nothing has the highlight.
      if (FocusManager.instance.primaryFocus?.context != null) ..._describePlace(),
    };
  }

  BuildContext get _front => FocusManager.instance.primaryFocus!.context!;

  /// Where someone is, and what plays there.
  Map<String, Object?> _describePlace() {
    final session = SessionScope.maybeOf(_front);
    final playback = session?.player.playback.state.value;
    String? screen;
    _front.visitAncestorElements((element) {
      final name = '${element.widget.runtimeType}';
      screen = name.endsWith('Screen') && !name.startsWith('_') && name != '$FrontScreen' ? name : null;
      return screen == null;
    });
    return {
      'screen': screen,
      'highlight': readHighlight(_front),
      'rowLength': _front.findAncestorWidgetOfExactType<CardRow>()?.count,
      'server': session?.account.serverId,
      'person': session?.account.userId,
      if (session != null && !session.player.isIdle) ...{
        'playing': playback?.item?.id,
        'phase': playback?.phase.name,
        'method': playback?.method?.value,
        'position': session.player.playback.position.value.inMilliseconds,
        'isStalled': playback?.isStalled,
        'audio': playback?.audioIndex,
        'subtitle': playback?.subtitleIndex,
      },
    };
  }

  void _begin() {
    _frames.clear();
    _last = beginRun();
  }

  /// What came of the last command that did something on the screen.
  Future<Map<String, Object?>> _timePress() async {
    final run = _last;
    final isWhole = await run.settle();
    return {...run.close(_frames), 'isWhole': isWhole, ..._describePlace()};
  }

  Future<Map<String, Object>> _timeOpening(Run run, Map<LaunchPoint, int>? known) async {
    final isWhole = await run.settle();
    final launch = known ?? readLaunch();
    final origin = findOrigin(launch, program: Platform.resolvedExecutable.split('/').last);
    final from = launch[origin] ?? run.start;
    int ms(int time) => (time - from) ~/ 1000;
    final times = {
      for (final MapEntry(key: point, value: time) in launch.entries) point.name: ms(time),
      'line': ms(run.start),
      ...run.close(_frames, from: from),
    };
    _logger.debug(
      'Opened, in ms since the ${origin?.name ?? 'first line'}: ${times.entries.map((entry) => '${entry.key} ${entry.value}').join(', ')}',
    );
    return {...times, 'isWhole': isWhole, 'from': ?origin?.name, 'process id': pid};
  }

  /// Someone on a test server, who is watching from then on. With `isAlone` everyone else is removed, so that the app
  /// opens on the home screen.
  Future<void> _signIn(Map<String, Object?> person) async {
    final services = ServicesScope.of(_front);
    final server = await services.connector.connect(person['url']! as String);
    final account = await SignIn(
      server: server,
      client: services.createClient(OneAddress(server.baseUrl)),
      accounts: services.accounts,
    ).withPassword(username: person['username']! as String, password: person['password']! as String);
    if (person['isAlone'] == true) {
      for (final other in [...services.accounts.all.value.where((other) => other.id != account?.id)]) {
        await services.accounts.remove(other);
      }
    }
  }

  /// As if its card was pressed.
  Future<void> _open(String id) async {
    final item = await SessionScope.of(_front).library.getItem(id);
    _begin();
    openItem(_front, item);
  }

  void _go(Place place) {
    final session = SessionScope.of(_front);
    Navigator.of(_front).popUntil((route) => route.isFirst);
    _begin();
    session.places.add(place);
  }

  LogicalKeyboardKey _find(String key) => _keys[key] ?? (throw ArgumentError.value(key, 'key', 'Not on the remote'));

  /// The same message the TV sends for its Back key.
  void _goBack() {
    _begin();
    ServicesBinding.instance.channelBuffers.push(
      SystemChannels.navigation.name,
      SystemChannels.navigation.codec.encodeMethodCall(const MethodCall('popRoute')),
      (_) {},
    );
  }

  void _press(LogicalKeyboardKey key, {String? character}) {
    _begin();
    _send(KeyDownEvent(physicalKey: _physical(key), logicalKey: key, character: character, timeStamp: Duration.zero));
    _send(KeyUpEvent(physicalKey: _physical(key), logicalKey: key, timeStamp: Duration.zero));
  }

  /// As if held down, at the rate a remote repeats.
  Future<void> _hold(LogicalKeyboardKey key, int count) async {
    final physical = _physical(key);
    _begin();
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
