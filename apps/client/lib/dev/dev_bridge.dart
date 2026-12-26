import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:core/core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import '../app.dart';
import '../components/card_row.dart';
import '../components/desk_text.dart';
import '../input/back.dart';
import '../input/front_screen.dart';
import '../logger.dart';
import '../platform/platform.dart';
import '../scope.dart';
import '../screens/open_item.dart';
import 'app_launch.dart';
import 'busy.dart';
import 'heard_keys.dart';
import 'screen_reader.dart';
import 'this_device.dart';
import 'timing.dart';

/// Lets a developer's PC press keys, take screenshots, read the log and take times.
/// Only in builds made with `--dart-define=DEV_BRIDGE`, see `tool/device/bridge.py`.
class DevBridge {
  DevBridge(this._base, this._logger);

  static const _retryDelay = Duration(seconds: 3);

  /// Long enough for the answer to a command to get there first.
  static const _leaveDelay = Duration(milliseconds: 500);

  /// How long an app with a place of its own waits for the next command.
  static const _patience = Duration(minutes: 2);

  /// No finger of a person has this number.
  static const _finger = 1 << 20;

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
  late final _heard = HeardKeys(onUse: _onUse);

  /// Lets the screen go off again.
  Timer? _sleep;

  /// Whether the app was opened with `-apart`, and what ends it then.
  bool _isApart = false;
  Timer? _end;

  /// What the last command did on the screen, or else the start of the app.
  late Run _last;
  int? _firstLineMs;
  late final Future<Map<String, Object>> _opening;

  /// With the run that began with the app. Without [launch], the device is asked when that was.
  void start(Run opening, {Map<LaunchPoint, int>? launch}) {
    _last = opening;
    _logger.sink = (line) => unawaited(_post('/log', 'text/plain; charset=utf-8', utf8.encode(line)));
    SchedulerBinding.instance.addTimingsCallback(_onFrames);
    HardwareKeyboard.instance.addHandler(_heard.onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_heard.onPointer);
    FocusManager.instance.addListener(_heard.onFocus);
    AppLifecycleListener(onStateChange: (state) => _tellUse(state.name));
    _opening = _timeOpening(opening, launch);
    unawaited(_follow());
  }

  /// Whoever touches the app while a test has it wants the device back. Then it closes by itself, because the bridge may be
  /// gone, or waits for what a command brings.
  void _onUse(String what) {
    _tellUse(what);
    if (_isApart) {
      Timer(_leaveDelay, () => unawaited(ThisDevice.close()));
    }
  }

  /// Somebody may want the device. Whoever measures on it hears of that at once, and not with the next answer.
  void _tellUse(String what) => unawaited(_post('/use', 'text/plain; charset=utf-8', utf8.encode(what)));

  void _onFrames(List<FrameTiming> frames) {
    _frames.addAll(frames);
    if (_frames.length > _mostFrames) {
      _frames.removeRange(0, _frames.length - _mostFrames);
    }
  }

  /// Whoever opens the app next wants to be where they were, and not in what is left of a test.
  void _endWithoutMore() {
    _end?.cancel();
    if (_isApart) {
      _end = Timer(_patience, () => unawaited(ThisDevice.close()));
    }
  }

  Future<void> _follow() async {
    _isApart = (await ThisDevice.describe())['isApart'] == true;
    if (!_isApart) {
      // No test that runs by itself does that.
      _tellUse('opened the app');
    }
    _endWithoutMore();
    while (true) {
      try {
        final response = await (await _client.getUrl(_base.resolve('/next'))).close();
        final body = await response.transform(utf8.decoder).join();
        if (response.statusCode == HttpStatus.ok) {
          _endWithoutMore();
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
        _begin();
        goBack();
      case 'key':
        _press(_find(value));
      case 'hold':
        final [key, count] = value.split(' ');
        await _hold(_find(key), int.parse(count));
      // Letters for a field at a desk come from the system and not from the keys.
      case 'type' when DeskText.inUse != null:
        _begin();
        _heard.ignore(() => DeskText.fill(value));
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
      // Somebody has opened it for themselves since the test was here.
      case 'leave' when value == 'apart' && !_isApart:
        break;
      case 'leave':
        Timer(_leaveDelay, () => unawaited(_leave()));
      case 'hide':
        await ThisDevice.hide();
      case 'device':
        return ThisDevice.describe();
      case 'awake':
        await _stayAwake(Duration(seconds: int.parse(value)));
      case 'drag':
        final [fromX, fromY, toX, toY, ms] = [...value.split(' ').map(int.parse)];
        await _drag((fromX, fromY), (toX, toY), Duration(milliseconds: ms));
      case 'jump':
        return _jump(value);
      case 'subtitle':
        return _showSubtitle(int.tryParse(value));
      case 'picture':
        return _describePicture();
      case 'shot':
        await _screenshot(value);
      case 'frames':
        final frames = [..._frames];
        _frames.clear();
        return summarizeFrames(frames);
      case 'heard':
        return {'keys': _heard.take()};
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
      'keptPicturesMb': PaintingBinding.instance.imageCache.currentSizeBytes >> 20,
      'focus': '${FocusManager.instance.primaryFocus?.context?.widget}',
      'state': WidgetsBinding.instance.lifecycleState?.name,
      // Behind another app nothing has the highlight.
      if (FocusManager.instance.primaryFocus?.context != null) ...{
        'isBusy': isBusy(ServicesScope.of(_front), SessionScope.maybeOf(_front)),
        ..._describePlace(),
      },
    };
  }

  ClientPlatform get _platform => ServicesScope.of(rootBoundary.currentContext!).platform;

  Future<void> _leave() async {
    await _platform.exit();
    await ThisDevice.close();
  }

  /// Even when nobody touches the screen, and not for long after the last word from the bridge.
  Future<void> _stayAwake(Duration time) async {
    _sleep?.cancel();
    _sleep = Timer(time, () => unawaited(_platform.keepScreenOn(isOn: false)));
    await _platform.keepScreenOn(isOn: true);
  }

  /// A finger that goes from one place to another, both in hundredths of the screen, and throws what is under it.
  Future<void> _drag((int, int) from, (int, int) to, Duration time) async {
    final view = WidgetsBinding.instance.platformDispatcher.implicitView!;
    final screen = view.physicalSize / view.devicePixelRatio;
    Offset find((int, int) place) => Offset(place.$1 * screen.width, place.$2 * screen.height) / 100;
    void send(PointerEvent event) => _heard.ignore(() => GestureBinding.instance.handlePointerEvent(event));

    _begin();
    final (start, end) = (find(from), find(to));
    final watch = Stopwatch()..start();
    send(PointerDownEvent(pointer: _finger, position: start));
    for (var place = start; place != end;) {
      await SchedulerBinding.instance.endOfFrame;
      final next = Offset.lerp(start, end, min(1, watch.elapsedMicroseconds / time.inMicroseconds))!;
      send(PointerMoveEvent(pointer: _finger, position: next, delta: next - place, timeStamp: watch.elapsed));
      place = next;
    }
    send(PointerUpEvent(pointer: _finger, position: end, timeStamp: watch.elapsed));
  }

  /// To a second of what plays, or to `live`. Ends when the picture is there.
  Future<Map<String, Object?>> _jump(String to) async {
    final player = SessionScope.of(_front).player;
    final watch = Stopwatch()..start();
    await (to == 'live' ? player.catchUp() : player.seekTo(Duration(seconds: int.parse(to))));
    return {'tookMs': watch.elapsedMilliseconds, ..._describePlace()};
  }

  /// Shows these subtitles, and measures how long it takes until one of them is there. The place then says so.
  Future<Map<String, Object?>> _showSubtitle(int? index) async {
    final player = SessionScope.of(_front).player;
    final Playback(:subtitle, :subtitlePictures, :styledSubtitles) = player.playback;
    final watch = Stopwatch()..start();
    late final List<void Function()> stops;
    void look() {
      if (!subtitle.value.isEmpty ||
          styledSubtitles.value != null ||
          (subtitlePictures.value?.pictures.isNotEmpty ?? false)) {
        _firstLineMs = watch.elapsedMilliseconds;
        for (final stop in stops) {
          stop();
        }
      }
    }

    _firstLineMs = null;
    stops = [
      for (final part in <Observable<Object?>>[subtitle, subtitlePictures, styledSubtitles]) part.listen((_) => look()),
    ];
    await player.selectSubtitle(index);
    return _describePlace();
  }

  /// What the screen shows of a video, and who decodes it.
  Future<Map<String, Object?>> _describePicture() async {
    final playback = SessionScope.of(_front).player.playback;
    final (shown, work) = await (playback.getShownRange(), playback.getPictureWork()).wait;
    return {
      'range': shown?.range.value,
      'isConverted': shown?.isConverted,
      'decoder': work?.decoder.name,
      'dropped': work?.dropped,
      'tries': work?.tries,
      ..._describePlace(),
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
        'firstLineMs': _firstLineMs,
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
    if (person['isAlone'] == true) {
      await ThisDevice.checkMayForget();
    }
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
    _begin();
    SessionScope.of(_front).goTo(place, Navigator.of(_front));
  }

  LogicalKeyboardKey _find(String key) => _keys[key] ?? (throw ArgumentError.value(key, 'key', 'Not on the remote'));

  void _press(LogicalKeyboardKey key, {String? character}) {
    _useKeys();
    _begin();
    _send(KeyDownEvent(physicalKey: _physical(key), logicalKey: key, character: character, timeStamp: Duration.zero));
    _send(KeyUpEvent(physicalKey: _physical(key), logicalKey: key, timeStamp: Duration.zero));
  }

  /// As if held down, at the rate a remote repeats.
  Future<void> _hold(LogicalKeyboardKey key, int count) async {
    final physical = _physical(key);
    _useKeys();
    _begin();
    _send(KeyDownEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero));
    for (var i = 0; i < count; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      _send(KeyRepeatEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero));
    }
    _send(KeyUpEvent(physicalKey: physical, logicalKey: key, timeStamp: Duration.zero));
  }

  /// After a finger the first key of a person only shows the highlight. One of the bridge does what it says.
  void _useKeys() => ServicesScope.of(rootBoundary.currentContext!).hands?.useKeys();

  PhysicalKeyboardKey _physical(LogicalKeyboardKey key) => PhysicalKeyboardKey(key.keyId);

  void _send(KeyEvent event) {
    _heard.ignore(() {
      HardwareKeyboard.instance.handleKeyEvent(event);
      // ignore: deprecated_member_use
      ServicesBinding.instance.keyEventManager.keyMessageHandler?.call(KeyMessage([event], null));
    });
  }

  Future<void> _screenshot(String name) async {
    final context = rootBoundary.currentContext;
    final boundary = context?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) {
      return;
    }

    // Sharper than the screen it would only take longer. A TV of LG has fewer pixels for each point than others.
    final image = await boundary.toImage(pixelRatio: min(1.6, View.of(context!).devicePixelRatio));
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
