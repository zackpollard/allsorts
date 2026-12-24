import 'dart:math';

import 'package:core/core.dart';
import 'package:core/src/playback/file_gauge.dart';
import 'package:test/test.dart';

/// A player that takes in a whole file as far as it has room, and never says how much it has. What it has no room for
/// waits in the connection, and what that has no room for stays on the server. All times in seconds.
class _Player {
  _Player({this.bitrate = 26e6, this.line = 100e6, this.scenes = const [1], this.position = 0, double length = 600})
    : _upTo = [0] {
    for (var at = 0.0; at < length; at += step) {
      _upTo.add(_upTo.last + bitrate * scenes[at ~/ 7 % scenes.length] * step);
    }
    _came = _taken = _bitsAt(position);
  }

  static const step = 0.05;
  static const room = (bytes: 64000000, length: Duration(seconds: 35), pieces: Duration.zero);
  static const _connection = 2500000 * 8;

  final double bitrate;

  /// Bits per second that fit through.
  double line;

  /// How much more or less than usual parts of the film need, over and over.
  final List<double> scenes;
  double position;
  bool isPaused = false;

  /// It has enough and still does not go on.
  bool isHanging = false;

  /// How many seconds of the film it shows in one.
  double speed = 1;

  /// How many bits the film has up to each step.
  final List<double> _upTo;
  late double _came;
  late double _taken;
  double _received = 0;
  double _now = 0;
  bool _isWaiting = true;
  final _gauge = FileGauge();

  double get _length => (_upTo.length - 1) * step;

  double get buffered => _placeOf(_came) - position;

  double _bitsAt(double place) => _upTo[min((place / step).round(), _upTo.length - 1)];

  double _placeOf(double bits) {
    var (low, high) = (0, _upTo.length - 1);
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      _upTo[middle] <= bits + 1 ? low = middle : high = middle - 1;
    }
    return low * step;
  }

  void _pass() {
    _now += step;
    final comes = [line * step, _taken + _connection - _came, _upTo.last - _came].reduce(min);
    _came += comes;
    _received += comes * lineOverhead;
    final most = min(_bitsAt(position) + room.bytes * 8, _bitsAt(position + room.length.inSeconds));
    _taken = max(_taken, min(_came, most));
    final left = _placeOf(_taken) - position;
    _isWaiting = _came < _upTo.last && (left <= step || _isWaiting && left < 5);
    position += _isWaiting || isPaused || isHanging || position >= _length ? 0 : step * speed;
  }

  /// What the gauge says after another second.
  double? look() {
    for (var i = 0; i < 1 / step; i++) {
      _pass();
    }
    final buffered = _gauge.measure(
      at: DateTime.utc(2026).add(_toDuration(_now)),
      received: _received ~/ 8,
      waiting: (_came - _taken) ~/ 8,
      position: _toDuration(position),
      isStalled: _isWaiting || isHanging,
      bitrate: bitrate.round(),
      length: _toDuration(_length),
      room: room,
      speed: speed,
    );
    return buffered == null ? null : buffered.inMilliseconds / 1000;
  }

  static Duration _toDuration(double seconds) => Duration(microseconds: (seconds * 1e6).round());
}

/// How far off the gauge was in each of the next [seconds], leaving out what it did not know.
List<double> _compare(_Player player, int seconds) => [
  for (var i = 0; i < seconds; i++)
    if (player.look() case final double said) (said - player.buffered).abs(),
];

void main() {
  for (final (name, create, most) in <(String, _Player Function(), double)>[
    ('a large film, of which the player has room for so many bytes', _Player.new, 1),
    ('a small film, of which it has room for so many seconds', () => _Player(bitrate: 4e6), 1),
    ('a film with quiet and busy scenes', () => _Player(scenes: const [0.7, 1, 1.4, 0.9]), 3),
    ('a film that goes on in the middle', () => _Player(position: 300), 1),
    ('a film on a line that only just does', () => _Player(line: 32e6), 1),
  ]) {
    test('knows how much there is of $name', () {
      final player = create();
      _compare(player, 120);

      final off = _compare(player, 60);

      expect(off, hasLength(60));
      expect(off.reduce(max), lessThan(most));
    });
  }

  for (final (name, bitrate, scenes, most) in [
    ('a large film', 26e6, const [1.0], 1.5),
    ('a small film', 4e6, const [1.0], 1.5),
    ('a film with quiet and busy scenes', 26e6, const [0.7, 1.0, 1.4, 0.9], 5.0),
  ]) {
    test('sees it shrink to nothing when the line becomes too slow for $name, and grow again', () {
      final player = _Player(bitrate: bitrate, scenes: scenes);
      _compare(player, 60);

      player.line = bitrate / 2;
      final off = _compare(player, 90);
      expect(player.buffered, lessThan(7));
      player.line = 100e6;
      off.addAll(_compare(player, 40));

      expect(off, hasLength(greaterThan(125)));
      expect(off.reduce(max), lessThan(most));
    });
  }

  test('sees it shrink by a second each second when nothing comes any more', () {
    final player = _Player();
    _compare(player, 60);

    player.line = 0;
    final said = [for (var i = 0; i < 10; i++) player.look()!];

    expect(said.first - said.last, closeTo(9, 0.5));
  });

  test('knows nothing on a line that is too slow from the start until the picture stands still', () {
    final player = _Player(line: 13e6);

    final said = [for (var i = 0; i < 40; i++) (said: player.look(), isWaiting: player._isWaiting)];

    final known = said.indexWhere((look) => look.said != null);
    expect(said[known].isWaiting, isTrue);
  });

  test('stays as it is while the video is paused', () {
    final player = _Player();
    _compare(player, 60);

    player.isPaused = true;
    final off = _compare(player, 60);

    expect(off.reduce(max), lessThan(1.5));
  });

  test('ends with the film', () {
    final player = _Player(length: 100);
    _compare(player, 60);

    final off = _compare(player, 38);

    expect(off.reduce(max), lessThan(1.5));
    expect(player.look(), lessThan(2.5));
  });

  test('does not call it full while a busy scene empties it on a line that only does for the average', () {
    final player = _Player(
      bitrate: 10e6,
      line: 12e6,
      scenes: [for (var i = 0; i < 28; i++) i < 14 ? 0.4 : 1.6],
      length: 400,
    );
    _compare(player, 60);

    final off = _compare(player, 130);

    expect(player.buffered, lessThan(20));
    expect(off.reduce(max), lessThan(4));
    expect(off, hasLength(lessThan(130)));
  });

  test('knows nothing rather than calling it empty while the picture moves on', () {
    final player = _Player(scenes: [for (var i = 0; i < 28; i++) i < 14 ? 1.7 : 0.3], length: 200);
    _compare(player, 110);

    player.line = 5e6;
    final said = [for (var i = 0; i < 60; i++) (said: player.look(), buffered: player.buffered)];

    expect(said.last.buffered, greaterThan(10));
    expect(said.last.said, isNull);
    expect(said.where((look) => look.said == 0), hasLength(lessThan(6)));
  });

  test('says how much there is in a player that hangs although it is full', () {
    final player = _Player();
    _compare(player, 60);

    player.isHanging = true;
    final off = _compare(player, 30);

    expect(off, hasLength(30));
    expect(off.reduce(max), lessThan(1.5));
  });

  for (final share in [0.8, 0.95, 1.1]) {
    test('says nothing for long that busy and quiet scenes make wrong, with $share of what the film needs', () {
      final player = _Player(
        bitrate: 10e6,
        scenes: const [1.2, 1.3, 1.6, 1.4, 1.2, 1.1, 0.6, 0.5, 0.7, 0.8, 0.9, 0.7],
        length: 1200,
      );
      _compare(player, 60);

      player.line = 10e6 * share;
      final said = [for (var i = 0; i < 600; i++) (said: player.look(), left: player.buffered)];

      expect(said.where((look) => (look.said ?? 0) > 10 && look.left < 4), isEmpty);
      expect(said.where((look) => look.said != null), hasLength(greaterThan(100)));
    });
  }

  test('does not know what to say when the picture stops although there should be enough', () {
    final player = _Player(bitrate: 10e6);
    _compare(player, 60);
    player.line = 5e6;
    _compare(player, 10);
    expect(player.look(), greaterThan(10));

    player.isHanging = true;

    expect(player.look(), isNull);
  });

  test('is content with the end of the film, whatever else comes in', () {
    final player = _Player(bitrate: 10e6, length: 100);
    _compare(player, 85);
    final (sut, last) = (player._gauge, player._received ~/ 8);

    for (var second = 1; second <= 10; second++) {
      final position = player.position + second;
      final said = sut.measure(
        at: DateTime.utc(2026).add(_Player._toDuration(player._now + second)),
        received: last + second * 2000000,
        waiting: 0,
        position: _Player._toDuration(position),
        isStalled: false,
        bitrate: 10000000,
        length: const Duration(seconds: 100),
        room: _Player.room,
      );
      expect(said, anyOf(isNull, lessThanOrEqualTo(_Player._toDuration(100 - position))));
    }
  });

  test('stays full while the film runs faster', () {
    final player = _Player(bitrate: 10e6)..speed = 3;
    _compare(player, 60);

    final off = _compare(player, 60);

    expect(off, hasLength(60));
    expect(off.reduce(max), lessThan(3));
  });

  test('is not full yet when more waits right after a jump than the player can take at once', () {
    Duration? look(FileGauge sut, int second, {required int received}) => sut.measure(
      at: DateTime.utc(2026).add(Duration(seconds: second)),
      received: received,
      waiting: fullConnection,
      position: Duration.zero,
      isStalled: false,
      bitrate: 20000000,
      length: const Duration(hours: 1),
      room: _Player.room,
    );

    final sut = FileGauge();
    look(sut, 0, received: 0);

    expect(look(sut, 1, received: 12000000), isNull);
    expect(look(sut, 2, received: 14000000), greaterThan(const Duration(seconds: 20)));
  });

  test('has no more than the player goes on with, however much waits, when a film that ran dry comes again', () {
    final player = _Player();
    _compare(player, 60);
    player.line = 0;
    _compare(player, 60);

    final sut = player._gauge;
    final said = [
      for (var second = 1; second <= 6; second++)
        sut.measure(
          at: DateTime.utc(2026).add(_Player._toDuration(player._now + second)),
          received: player._received ~/ 8 + second * 1000000,
          waiting: second < 2 ? 0 : fullConnection,
          position: _Player._toDuration(player.position),
          isStalled: true,
          bitrate: 5000000,
          length: const Duration(hours: 1),
          room: _Player.room,
        ),
    ];

    expect(said.nonNulls.first, greaterThan(Duration.zero));
    expect(said.nonNulls.last, restartBuffer);
  });

  test('starts over when the clock of the device is put back', () {
    final player = _Player();
    _compare(player, 60);

    player._now -= 3600;

    expect(player.look(), isNull);
  });
}
