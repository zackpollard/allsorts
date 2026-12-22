import 'dart:math';

import 'package:core/core.dart';
import 'package:core/src/playback/buffer_gauge.dart';
import 'package:test/test.dart';

/// A player that loads one piece after another and never says how much it has, on a channel or a running recording.
/// All times in seconds.
class _Player {
  _Player({
    this.pieces = const [3],
    this.bitrate = 7e6,
    this.line = 50e6,
    this.other = 0,
    this.position = 0,
    int before = 5,
  }) : _count = before,
       _made = [for (var i = 0; i < before; i++) pieces[i % pieces.length]].fold(0, (a, b) => a + b),
       _loaded = position;

  static const step = 0.05;
  static const piecesAhead = 6;
  static const _bytesPerEntry = 92;

  /// How long they are, over and over.
  final List<double> pieces;
  final double bitrate;

  /// Bits per second that fit through, and that something else on the device takes up.
  double line;
  final double other;
  double position;
  double comesIn = 1;
  bool isPaused = false;

  /// How many pieces there are, and how much video that makes.
  int _count;
  double _made;
  double _next = 0;
  double _loaded;
  double _left = 0;
  double _asksIn = 0;

  /// Until our own look at the list, which knows nothing of the player's.
  double readsIn = 0;
  int _seen = 0;
  double _received = 0;
  double _now = 0;
  bool _isWaiting = true;
  final _list = GrowingList(Uri.parse('http://server/live.m3u8'));
  int _known = 0;

  /// When the newest piece came. [GrowingSession] works that out from when it was due.
  double _grewAt = 0;
  double _listedAt = 0;
  final _gauge = BufferGauge();

  double get buffered => _loaded + (_left > 0 ? _lengthOf(_index) * (1 - _left / _sizeOf(_index)) : 0) - position;

  late int _index = (position / (_made / _count)).round();

  double _lengthOf(int index) => pieces[index % pieces.length];

  /// No two pieces weigh the same.
  double _sizeOf(int index) => _lengthOf(index) * bitrate * (0.8 + 0.4 * ((index * 7) % 5) / 4) * lineOverhead;

  void _pass() {
    _now += step;
    _next += step * comesIn;
    if (_next >= _lengthOf(_count)) {
      _next -= _lengthOf(_count);
      _made += _lengthOf(_count);
      _grewAt = _now;
      _count++;
    }
    _received += other * step;
    _readOwnList();
    var room = line * step;
    while (room > 0) {
      if (_left <= 0 && !_askNext()) {
        break;
      }
      final taken = min(room, _left);
      room -= taken;
      _left -= taken;
      _received += taken;
      if (_left <= 0) {
        _loaded += _lengthOf(_index++);
      }
    }
    _asksIn -= step;
    _isWaiting = buffered <= step || _isWaiting && buffered < 3;
    position += _isWaiting || isPaused ? 0 : step;
  }

  bool _askNext() {
    if (_loaded - position >= piecesAhead * pieces.reduce(max)) {
      return false;
    }

    if (_index >= _seen && _asksIn <= 0) {
      _asksIn = pieces.reduce(max) / 2;
      _seen = _count;
      _received += _count * _bytesPerEntry * 8;
    }
    _left = _index < _seen ? _sizeOf(_index) : 0;
    return _left > 0;
  }

  void _readOwnList() {
    readsIn -= step;
    if (readsIn > 0) {
      return;
    }

    readsIn = 3;
    _listedAt = _now;
    _received += _count * _bytesPerEntry * 8;
    if (_count > _known) {
      _known = _count;
      _list.read(
        [
          '#EXT-X-TARGETDURATION:${pieces.reduce(max).ceil()}',
          for (var i = 0; i < _count; i++) '#EXTINF:${_lengthOf(i)},\nhls/${'0' * 70}$i.ts',
        ].join('\n'),
      );
    }
  }

  /// What the gauge says after another second.
  double? look() {
    for (var i = 0; i < 1 / step; i++) {
      _pass();
    }
    final buffered = _gauge.measure(
      at: _toTime(_now),
      received: _received ~/ 8,
      position: _toDuration(position),
      list: _list,
      listedAt: _toTime(_listedAt),
      bitrate: bitrate.round(),
      piecesAhead: piecesAhead,
      isNewestLoaded: _now - _grewAt > pieces.reduce(max) / 2,
    );
    return buffered == null ? null : buffered.inMilliseconds / 1000;
  }

  static DateTime _toTime(double seconds) => DateTime.utc(2026).add(_toDuration(seconds));

  static Duration _toDuration(double seconds) => Duration(microseconds: (seconds * 1e6).round());
}

/// How far off the gauge was in each of the next [seconds], leaving out what it did not know.
List<double> _compare(_Player player, int seconds) => [
  for (var i = 0; i < seconds; i++)
    if (player.look() case final double said) (said - player.buffered).abs(),
];

void main() {
  for (final (name, create, most) in <(String, _Player Function(), double)>[
    ('a channel that plays well', _Player.new, 1),
    ('a channel in 4K', () => _Player(bitrate: 22e6), 1),
    ('pieces of six seconds', () => _Player(pieces: const [6], before: 3), 1.5),
    ('uneven pieces', () => _Player(pieces: const [4, 2], before: 4), 1),
    ('a channel that was rewound', () => _Player(before: 200, position: 60), 1),
    ('a channel that has been on for two hours', () => _Player(before: 2400, position: 7191), 1),
    ('something else that comes in as well', () => _Player(other: 150e3), 1),
  ]) {
    test('knows how much there is of $name', () {
      for (final readsIn in [0.0, 0.5, 1.0, 1.5, 2.0, 2.5]) {
        final player = create()..readsIn = readsIn;
        _compare(player, 20);

        final off = _compare(player, 120);

        expect(off, hasLength(120));
        expect(off.reduce(max), lessThan(most));
      }
    });
  }

  test('sees it shrink to nothing when the channel stops, and grow again', () {
    final player = _Player();
    _compare(player, 20);

    player.comesIn = 0;
    final off = _compare(player, 20);
    expect(player.look(), lessThan(0.1));
    player.comesIn = 1.5;
    off.addAll(_compare(player, 60));

    expect(off, hasLength(80));
    expect(off.reduce(max), lessThan(1.5));
  });

  test('sees it shrink to nothing when the line becomes too slow', () {
    final player = _Player();
    _compare(player, 20);

    player.line = 4e6;
    final off = _compare(player, 60);

    expect(player.buffered, lessThan(3));
    expect(off, hasLength(60));
    expect(off.reduce(max), lessThan(3));
  });

  test('knows nothing on a line that never rests until the picture stands still', () {
    final player = _Player(line: 4e6);

    final said = [for (var i = 0; i < 30; i++) (said: player.look(), position: player.position)];

    final known = said.indexWhere((look) => look.said != null);
    expect(known, greaterThan(0));
    expect(said[known].said, 0);
    expect(said[known].position, said[known - 1].position);
  });

  test('keeps count while the video is paused', () {
    final player = _Player();
    _compare(player, 20);

    player.isPaused = true;
    final off = _compare(player, 60);

    expect(player.buffered, greaterThan(_Player.piecesAhead * 3));
    expect(off.reduce(max), lessThan(1.5));
  });

  test('starts over when the clock of the device is put back', () {
    final player = _Player();
    _compare(player, 20);

    player._now -= 3600;

    expect(player.look(), isNull);
  });
}
