import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import '../../constants.dart';
import '../shared/playlist_relay.dart';

/// Writes down what the player of a TV takes long over, and what else was going on then.
class PlayerWatch {
  PlayerWatch({
    required void Function(String line) log,
    required LoopbackRelay relay,
    required int Function() countEvents,
    this.isThorough = false,
    Future<String> Function(String path) read = _readFile,
    DateTime Function() now = DateTime.now,
  }) : _log = log,
       _relay = relay,
       _countEvents = countEvents,
       _read = read,
       _now = now {
    if (isThorough) {
      relay.onAnswered = (answer) => unawaited(_tell('The app gave the player $answer'));
    }
  }

  /// What is always written down by a thorough one. The rest comes too often.
  static const _told = {'create', 'prepare', 'dispose', 'seekTo'};

  /// What is always written down, because nobody knows which TVs want it.
  static const _rare = 'create on the thread that draws';

  final void Function(String line) _log;
  final LoopbackRelay _relay;

  /// What the player has said by itself until now.
  final int Function() _countEvents;
  final Future<String> Function(String path) _read;
  final DateTime Function() _now;

  /// Also writes down what does not take long, and when the app stood still. Only for development builds.
  final bool isThorough;

  /// What the player was asked and has not answered yet.
  final _calls = <({String name, DateTime since})>[];
  late final _pulses = [Pulse(_log), Pulse.apart(_log)];
  Timer? _rest;

  /// The player was asked [name], and [time] is what it takes over that.
  Future<void> follow(String name, Future<Duration> time) async {
    final call = (name: name, since: _now());
    _calls.add(call);
    _keepAwake();
    final patience = Timer.periodic(longCall, (timer) {
      // After one second, two, four and so on.
      if (timer.tick & (timer.tick - 1) == 0) {
        unawaited(_tell('The player still works on $name'));
      }
    });
    final taken = await time;
    patience.cancel();
    _calls.remove(call);
    if (taken > slowCall || name == _rare) {
      _log('The player took ${taken.inMilliseconds} ms over $name');
    }
    if (isThorough && _told.contains(name)) {
      await _tell('The player is done with $name after ${taken.inMilliseconds} ms');
    }
  }

  /// Nobody asks a player anything while it is paused, or gone.
  void _keepAwake() {
    if (!isThorough) {
      return;
    }

    _rest?.cancel();
    _rest = Timer(pulseRest, rest);
    for (final pulse in _pulses) {
      pulse.start();
    }
  }

  void rest() {
    _rest?.cancel();
    for (final pulse in _pulses) {
      pulse.stop();
    }
  }

  Future<void> _tell(String what) async {
    final now = _now();
    final calls = [for (final (:name, :since) in _calls) '$name for ${showSeconds(now.difference(since))}'];
    final answers = [for (final answer in _relay.answers) '$answer'];
    final events = _countEvents();
    final [memory, app, load] = await Future.wait(
      const ['/proc/meminfo', '/proc/self/status', '/proc/loadavg'].map(_read),
    );
    _log(
      '$what, at ${now.toIso8601String().substring(11, 23)}. Open: ${_list(calls)}. The app answers: ${_list(answers)}. '
      'Free: ${_find('MemAvailable', memory)}, taken: ${_find('VmRSS', app)}, swapped: ${_find('VmSwap', app)}. '
      'Busy: ${load.split(' ').first}. Events: $events',
    );
  }

  static String _list(List<String> what) => what.isEmpty ? 'nothing' : what.join(', ');

  static String _find(String name, String table) =>
      RegExp('^$name:\\s*(\\d+ kB)', multiLine: true).firstMatch(table)?[1] ?? 'unknown';

  static Future<String> _readFile(String path) async {
    try {
      return await File(path).readAsString();
    } on FileSystemException {
      return '';
    }
  }
}

/// Says when a thread did not get to do anything for a while: the one that draws, or one that does nothing else. Where only
/// the first stands still, something keeps it waiting. Where both do, the TV has no time for the app.
class Pulse {
  Pulse(this._log) : _isApart = false;
  Pulse.apart(this._log) : _isApart = true;

  final void Function(String line) _log;
  final bool _isApart;
  Timer? _timer;
  ReceivePort? _port;
  Isolate? _isolate;

  void start() {
    if (_isApart) {
      if (_port == null) {
        unawaited(_startApart(_port = ReceivePort()));
      }
      return;
    }

    _timer ??= _beat((gap) => _log('The app stood still for ${gap.inMilliseconds} ms'));
  }

  Future<void> _startApart(ReceivePort port) async {
    port.listen((gap) => _log('Another thread of the app stood still for $gap ms'));
    final isolate = await Isolate.spawn(_beatApart, port.sendPort);
    if (_port == port) {
      _isolate = isolate;
    } else {
      isolate.kill();
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _isolate?.kill();
    _isolate = null;
    _port?.close();
    _port = null;
  }

  static void _beatApart(SendPort port) => _beat((gap) => port.send(gap.inMilliseconds));

  static Timer _beat(void Function(Duration gap) onGap) {
    final watch = Stopwatch()..start();
    return Timer.periodic(pulse, (_) {
      final gap = watch.elapsed;
      watch.reset();
      if (gap > longPulse) {
        onGap(gap);
      }
    });
  }
}
