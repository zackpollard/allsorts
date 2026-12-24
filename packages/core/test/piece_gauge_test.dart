import 'dart:math';

import 'package:core/core.dart';
import 'package:core/src/playback/piece_gauge.dart';
import 'package:test/test.dart';

/// A player that asks for the next piece of a finished video once it has less than [_ahead] left, and never says how
/// much it has. All times in seconds.
class _Player {
  _Player({
    this.bitrate = 8e6,
    this.piece = 3,
    this.line = 60e6,
    this.scenes = const [1],
    this.length = 600,
    this.start = 0,
    this.speedOfServer = double.infinity,
  }) : position = start,
       _count = start ~/ piece;

  static const step = 0.05;
  static const _ahead = 19.0;

  double bitrate;
  final double piece;
  final double length;
  final double start;

  /// Bits per second that fit through.
  double line;

  /// For stretches of 0.05 seconds each, whether anything fits through. Over and over.
  List<bool> gaps = const [true];

  /// How much more or less than usual the pieces need, over and over.
  List<double> scenes;

  /// Bits per second that reach the device for something else.
  double others = 0;

  /// How many seconds of the video the server makes in one.
  final double speedOfServer;
  double position;
  bool isPaused = false;

  /// It has enough and still does not go on.
  bool isHanging = false;

  /// Whole pieces that are there, and how much of the next one.
  int _count;
  double _part = 0;
  bool _isAsking = false;
  double _received = 0;
  double _now = 0;
  bool _isWaiting = true;
  late PieceGauge _gauge = _begin();

  double get _made => speedOfServer.isFinite ? min(length, start + _now * speedOfServer) : length;

  double get buffered => min(length, (_count + _part) * piece) - position;

  PieceGauge _begin() =>
      PieceGauge(starts: [for (var at = 0.0; at < length; at += piece) _toDuration(at)], length: _toDuration(length));

  void open() => _gauge = _begin();

  void _pass() {
    _now += step;
    _received += others * step;
    final isThere = min(length, (_count + 1) * piece) <= _made;
    _isAsking = isThere && (_isAsking || buffered < _ahead) && _count * piece < length;
    if (_isAsking) {
      final size = bitrate * piece * scenes[_count % scenes.length];
      final comes = gaps[(_now / step).round() % gaps.length] ? min(line * step, size * (1 - _part)) : 0;
      _received += comes * lineOverhead;
      _part += comes / size;
      if (_part > 0.9999) {
        _count++;
        _part = 0;
        _isAsking = false;
      }
    }
    _isWaiting = position < length && (buffered <= step || _isWaiting && buffered < 5);
    position += _isWaiting || isPaused || isHanging || position >= length ? 0 : step;
  }

  void pass(int seconds) {
    for (var i = 0; i < seconds / step; i++) {
      _pass();
    }
  }

  /// What the gauge says after another second. Players say where they are twice a second.
  double? look({double? guess}) {
    pass(1);
    final buffered = _gauge.measure(
      at: DateTime.utc(2026).add(_toDuration(_now)),
      received: _received ~/ 8,
      position: _toDuration((position * 2).floor() / 2),
      isStalled: (_isWaiting || isHanging) && !isPaused,
      bitrate: (guess ?? bitrate).round(),
      ahead: _toDuration(_ahead),
      made: _toDuration(_made),
    );
    return buffered == null ? null : buffered.inMilliseconds / 1000;
  }

  static Duration _toDuration(double seconds) => Duration(microseconds: (seconds * 1e6).round());
}

/// How far off the gauge was in each of the next [seconds]. Null where it knew nothing.
List<double?> _compare(_Player player, int seconds, {double? guess}) => [
  for (var i = 0; i < seconds; i++)
    switch (player.look(guess: guess)) {
      final said? => (said - player.buffered).abs(),
      null => null,
    },
];

/// It was never further off than [most], and always knew but for some looks.
void _expectNear(List<double?> looks, double most, {int unknown = 0}) {
  expect(looks.where((look) => look == null), hasLength(lessThanOrEqualTo(unknown)));
  expect(looks.nonNulls.reduce(max), lessThan(most));
}

List<bool> _onAndOff(List<double> seconds) => [
  for (final (index, length) in seconds.indexed)
    for (var i = 0; i < length / _Player.step; i++) index.isEven,
];

void main() {
  for (final (name, create, soonest) in <(String, _Player Function(), int)>[
    ('pieces of 3 seconds', _Player.new, 20),
    ('pieces of 6 seconds of a large film', () => _Player(bitrate: 26e6, piece: 6), 26),
    ('pieces of 10 seconds', () => _Player(piece: 10), 34),
    ('quiet and busy scenes', () => _Player(piece: 6, scenes: const [0.7, 1, 1.4, 0.9]), 26),
  ]) {
    test('knows after a while how much there is of $name', () {
      final player = create()..pass(60);

      _expectNear(_compare(player, soonest).skipWhile((look) => look == null).toList(), 2.5);
      _expectNear(_compare(player, 60), 2.5);
    });
  }

  for (final piece in [3.0, 6.0, 10.0]) {
    test('sees it shrink to nothing when the line becomes too slow for pieces of $piece seconds, and grow again', () {
      final player = _Player(piece: piece);
      _compare(player, 60);

      player.line = 4e6;
      _expectNear(_compare(player, 60), 3, unknown: 20);
      expect(player.buffered, lessThan(7));
      player.line = 60e6;

      _expectNear(_compare(player, 60), 3, unknown: 20);
    });

    test('finds back after the line was gone and the scenes got quieter, with pieces of $piece seconds', () {
      final player = _Player(piece: piece);
      _compare(player, 60);
      player.line = 0;
      _compare(player, 40);

      player
        ..line = 60e6
        ..scenes = const [0.6];
      _compare(player, 45);

      _expectNear(_compare(player, 60), 3.5);
    });

    test('finds out how little the end titles need, with pieces of $piece seconds', () {
      final player = _Player(piece: piece);
      _compare(player, 60);

      player.scenes = const [0.3];

      _expectNear(_compare(player, 40), 9);
      _expectNear(_compare(player, 60), 3.5);
    });

    test('knows of nothing left when it is opened while the picture stands still, with pieces of $piece seconds', () {
      final player = _Player(piece: piece, line: 4e6)..pass(20);
      while (!player._isWaiting) {
        player.pass(1);
      }

      expect(player.look(), lessThan(1));
      expect(_compare(player, 40).nonNulls, hasLength(greaterThan(25)));
      expect(_compare(player, 40).nonNulls.reduce(max), lessThan(5.5));
    });

    test('does not call it full while the server makes the video too slowly, in pieces of $piece seconds', () {
      final player = _Player(piece: piece, speedOfServer: 0.9);

      expect(_compare(player, 200).nonNulls.fold(0.0, max), lessThan(4));
    });

    test('does not call it full on a line with gaps, with pieces of $piece seconds', () {
      final player = _Player(piece: piece, line: 12e6)..pass(40);
      player.gaps = _onAndOff(const [1.7, 2.3, 0.9, 1.6, 2.8, 2.2]);
      _compare(player, 20);

      expect(_compare(player, 60).nonNulls.fold(0.0, max), lessThan(4));
    });
  }

  for (final (piece, line, busy) in [(3.0, 14e6, 1.8), (6.0, 14e6, 1.8), (6.0, 12e6, 1.6), (10.0, 12e6, 1.6)]) {
    test('does not call it full while a busy scene empties it, with pieces of $piece s and a line of $line', () {
      final player = _Player(
        bitrate: 10e6,
        line: line,
        piece: piece,
        length: 1200,
        scenes: [for (var i = 0; i < 192 / piece; i++) i < 96 / piece ? 2 - busy : busy],
      );
      _compare(player, 80);

      final emptied = _compare(player, 80);
      expect(player.buffered, lessThan(6));
      expect(emptied.skip(10), everyElement(anyOf(isNull, lessThan(7))));

      expect(_compare(player, 40), everyElement(anyOf(isNull, lessThan(7))));
    });
  }

  for (final piece in [3.0, 6.0, 10.0]) {
    test('sees it fill up while the viewer pauses to let it load, with pieces of $piece seconds', () {
      final player = _Player(piece: piece);
      _compare(player, 60);
      player.line = 0;
      _compare(player, 40);
      expect(player.buffered, lessThan(1));

      player
        ..line = 20e6
        ..isPaused = true;
      _expectNear(_compare(player, 30), 3, unknown: 25);
      expect(player.buffered, greaterThan(19));

      player.isPaused = false;
      _expectNear(_compare(player, 60), 3.5, unknown: 30);
    });
  }

  test('says nothing is there rather than less than nothing when the server says how far it was before a jump', () {
    final player = _Player(start: 300, line: 4e6)..pass(5);
    PlayerRoom room(double seconds) =>
        (bytes: 0, length: Duration.zero, pieces: Duration(milliseconds: (seconds * 1000).round()));

    final said = [
      for (var second = 0; second < 5; second++)
        player._gauge.measure(
          at: DateTime.utc(2026).add(Duration(seconds: second)),
          received: second * 100000,
          position: const Duration(seconds: 300),
          isStalled: true,
          bitrate: 8000000,
          ahead: room(19).pieces,
          made: const Duration(seconds: 240),
        ),
    ];

    expect(said, everyElement(isNot(lessThan(Duration.zero))));
    expect(said.last, greaterThan(Duration.zero));
  });

  test('does not call it empty for long while the picture moves on because the scenes got quiet', () {
    final player = _Player(piece: 6, scenes: const [1.8, 1.5, 0.4, 0.4, 0.4, 0.4], length: 1200);
    _compare(player, 60);

    player.line = 4e6;
    final said = [for (var i = 0; i < 400; i++) (said: player.look(), left: player.buffered)];

    expect(said.where((look) => (look.said ?? 5) < 1 && look.left > 6), hasLength(lessThan(10)));
  });

  test('does not know what to say when the picture stops although there should be enough', () {
    final player = _Player(piece: 6);
    _compare(player, 60);
    expect(player.look(), greaterThan(10));

    player.isHanging = true;

    expect(player.look(), isNull);
  });

  test('finds pieces although other things keep coming in at a low rate', () {
    final player = _Player(piece: 6)..others = 450e3;

    _expectNear(_compare(player, 60).skip(30).toList(), 3);
  });

  for (final (name, line) in [('nothing comes any more', 0.0), ('next to nothing comes', 300e3)]) {
    test('sees it shrink by a second each second when $name', () {
      final player = _Player();
      _compare(player, 60);

      player.line = line;
      final said = [for (var i = 0; i < 16; i++) player.look()!];

      expect(said.first - said.last, closeTo(15, 1));
    });
  }

  test('does not take a trickle after the line was cut for a piece', () {
    final player = _Player(piece: 10);
    _compare(player, 60);
    player.line = 0;
    _compare(player, 3);

    player.line = 0.9e6;

    _expectNear(_compare(player, 10), 2.5);
  });

  for (final (name, guess, bitrate) in [('far more', 60e6, 8e6), ('less', 5e6, 8e6), ('a trickle', 0.4e6, 0.42e6)]) {
    test('finds out the bitrate of a video that was thought to need $name', () {
      final player = _Player(bitrate: bitrate)..pass(60);
      _compare(player, 30, guess: guess);

      _expectNear(_compare(player, 30, guess: guess), 2.5);
    });
  }

  test('stays as it is while the video is paused', () {
    final player = _Player();
    _compare(player, 60);

    player.isPaused = true;

    _expectNear(_compare(player, 60), 2.5);
  });

  test('ends with the video', () {
    final player = _Player(length: 100);
    _compare(player, 60);

    _expectNear(_compare(player, 38), 2.5);
    expect(player.look(), lessThan(2.5));
  });

  for (final (name, seconds) in [('the clock of the device is put back', -3600), ('nobody looked for a while', 30)]) {
    test('starts over when $name', () {
      final player = _Player();
      _compare(player, 60);

      player._now += seconds;

      expect(player.look(), isNull);
    });
  }
}
