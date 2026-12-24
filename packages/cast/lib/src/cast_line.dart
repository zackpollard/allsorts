import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'cast_exception.dart';
import 'cast_message.dart';
import 'constants.dart';

/// The way to a device: bytes in both directions, that nobody on the network can read.
abstract interface class CastChannel {
  /// Ends when the way does, whatever ended it.
  Stream<Uint8List> get incoming;

  /// What the device showed when the way was opened. It made that itself, so it says nothing without its proof.
  Uint8List get certificate;

  /// Never throws. What cannot be sent any more is lost, and [incoming] ends.
  void add(Uint8List data);

  void cut();
}

/// How a line came to its end.
enum LineEnd {
  /// We cut it.
  left,

  /// The device hung up, or something in between did.
  closed,

  /// The device has not said anything for too long.
  silent,

  /// Something came that nobody can read, or that was too long.
  damaged,
}

/// One line to one device. Whatever comes over it or happens to it ends the line at the worst, and is never thrown at
/// anyone who did not ask for anything.
class CastLine {
  CastLine(this._channel) {
    _pulse = Timer.periodic(pulseInterval, (_) => _beat());
    _incoming = _channel.incoming.listen(
      _read,
      onError: (_) => _finish(LineEnd.closed),
      onDone: () => _finish(LineEnd.closed),
    );
    connect(castDevice);
  }

  final CastChannel _channel;

  /// The device knows us by this. Everyone who speaks with it at the same time needs another name.
  final String name = 'sender-${Random.secure().nextInt(1 << 32)}';

  final _heard = StreamController<CastMessage>.broadcast();
  final _ended = Completer<LineEnd>();
  final _open = <int, Completer<Json>>{};
  late final Timer _pulse;
  late final StreamSubscription<Uint8List> _incoming;
  final _reader = MessageReader();

  // Not from one, so that answers to somebody else are not taken for ours.
  int _number = Random().nextInt(1 << 20);
  int _pulses = 0;

  /// Everything that the device and the pages on it say, except for signs of life. Ends with the line. An answer comes
  /// here before it comes to the one who asked, so whoever keeps count of what is said is never behind it.
  Stream<CastMessage> get heard => _heard.stream;

  Future<LineEnd> get ended => _ended.future;

  Uint8List get certificate => _channel.certificate;

  /// Begins to speak with the device, or with a page on it. Neither listens to anyone who did not do this.
  void connect(String target) => say(connectionNamespace, to: target, words: {'type': 'CONNECT'});

  void say(String namespace, {required String to, required Json words}) =>
      send(CastMessage.words(source: name, target: to, namespace: namespace, words: words));

  /// Says nothing when the line is over, as [ended] does that. Throws an [ArgumentError] when it is too long.
  void send(CastMessage message) {
    final data = message.write();
    if (!_ended.isCompleted) {
      _channel.add(data);
    }
  }

  /// Gives the answer, whatever it says. Throws a [CastException] when there is none.
  Future<Json> ask(String namespace, {required String to, required Json question, Duration limit = answerLimit}) async {
    if (_ended.isCompleted) {
      throw CastLineOver(await ended);
    }

    final number = ++_number;
    final answer = _open[number] = Completer<Json>();
    try {
      say(namespace, to: to, words: {...question, 'requestId': number});
      return await answer.future.timeout(limit);
    } on TimeoutException {
      throw CastUnanswered('${question['type']}');
    } finally {
      _open.remove(number);
    }
  }

  /// The next message in which [read] finds something. [what] says what it was, when it does not come.
  Future<T> next<T extends Object>(
    String what,
    T? Function(CastMessage message) read, {
    Duration limit = answerLimit,
  }) async {
    final found = Completer<T>();
    final listening = heard.listen(
      (message) {
        if (found.isCompleted) {
          return;
        }
        if (read(message) case final T value) {
          found.complete(value);
        }
      },
      onDone: () async {
        final end = await ended;
        if (!found.isCompleted) {
          found.completeError(CastLineOver(end));
        }
      },
    );
    try {
      return await found.future.timeout(limit);
    } on TimeoutException {
      throw CastUnanswered(what);
    } finally {
      unawaited(listening.cancel());
    }
  }

  /// Without a goodbye, which would end the page on the device. What plays there plays on.
  void cut() => _finish(LineEnd.left);

  void _beat() {
    if (_pulses == pulsesInVain) {
      return _finish(LineEnd.silent);
    }

    _pulses++;
    say(heartbeatNamespace, to: castDevice, words: {'type': 'PING'});
  }

  void _read(Uint8List data) {
    _pulses = 0;
    try {
      _reader.add(data).forEach(_take);
    } on FormatException {
      _finish(LineEnd.damaged);
    }
  }

  void _take(CastMessage message) {
    final type = message.words?['type'];
    if (message.namespace == heartbeatNamespace) {
      if (type == 'PING') {
        say(heartbeatNamespace, to: castDevice, words: {'type': 'PONG'});
      }
      return;
    }

    if (message.namespace == connectionNamespace && message.source == castDevice && type == 'CLOSE') {
      return _finish(LineEnd.closed);
    }

    if (!_heard.isClosed) {
      _heard.add(message);
    }
    if (message.words case {'requestId': final int number} && final Json words) {
      _open.remove(number)?.complete(words);
    }
  }

  void _finish(LineEnd end) {
    if (_ended.isCompleted) {
      return;
    }

    _ended.complete(end);
    _pulse.cancel();
    unawaited(_incoming.cancel());
    _channel.cut();
    for (final answer in _open.values) {
      answer.completeError(CastLineOver(end));
    }
    _open.clear();
    unawaited(_heard.close());
  }
}
