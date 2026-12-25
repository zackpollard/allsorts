import 'dart:async';

import 'package:core/core.dart';
import 'package:test/test.dart';

import 'growing_session_test.dart' show FakeRelay;
import 'growing_list_test.dart' show newList;

/// Hands out pieces when a test says so.
class _Relay extends FakeRelay {
  final pieces = <String, _Piece>{};

  @override
  Future<PieceAhead> fetch(Uri uri) async => pieces[uri.pathSegments.last] = _Piece(uri);
}

class _Piece implements PieceAhead {
  _Piece(Uri uri) : address = uri.replace(host: 'here');

  final _done = Completer<void>();
  bool isDropped = false;

  @override
  final Uri address;

  @override
  int received = 0;

  @override
  Future<void> get whole => _done.future;

  @override
  void drop() => isDropped = true;

  Future<void> come() async {
    received = 100;
    _done.complete();
    await pumpEventQueue();
  }

  Future<void> fail() async {
    _done.completeError(const PlayerException('gone'));
    await pumpEventQueue();
  }
}

Duration _at(num seconds) => Duration(milliseconds: (seconds * 1000).round());

void main() {
  late _Relay relay;

  /// Pieces of three seconds.
  NextPieces newSut({num from = 7, int count = 2}) {
    relay = _Relay();
    final list = WholeList(newList(List.filled(10, 3)), of: Uri.parse('http://server/a/main.m3u8'));
    return NextPieces(list: list, relay: relay, from: _at(from), count: count);
  }

  Future<void> follow(NextPieces sut, num position, {bool isStuck = false}) async {
    sut.follow(_at(position), isStuck: isStuck);
    await pumpEventQueue();
  }

  test('fetches the first ones after each other, and is ready where they begin', () async {
    final sut = newSut();
    await follow(sut, 1);
    await follow(sut, 1);
    expect(relay.pieces.keys, ['x2.ts']);

    await relay.pieces['x2.ts']!.come();
    await follow(sut, 2);
    expect(relay.pieces.keys, ['x2.ts', 'x3.ts']);
    expect(sut.isReady(_at(6)), isFalse);
    await relay.pieces['x3.ts']!.come();
    await follow(sut, 3);

    expect(relay.pieces.keys, ['x2.ts', 'x3.ts']);
    expect((sut.isReady(_at(5.9)), sut.isReady(_at(6))), (false, true));
    expect((sut.findStart(_at(5.9)), sut.findStart(_at(6.4)), sut.received), (null, _at(6), 200));
  });

  test('goes on with those that still count when the picture was faster, and gives back the others', () async {
    final sut = newSut();
    await follow(sut, 6);
    final late = relay.pieces['x2.ts']!;
    await late.come();
    await follow(sut, 12.5);

    expect(relay.pieces.keys, ['x2.ts', 'x4.ts']);
    expect((late.isDropped, sut.isReady(_at(12.5)), sut.findStart(_at(12.5))), (true, false, null));
    expect(sut.received, 100);
  });

  test('begins at most a piece earlier than it has to, with whatever has come', () async {
    final sut = newSut();
    await follow(sut, 6);
    expect(sut.findStart(_at(6)), isNull);
    relay.pieces['x2.ts']!.received = 1;

    expect((sut.findStart(_at(6)), sut.findStart(_at(11)), sut.findStart(_at(12))), (_at(6), _at(6), null));
  });

  test('fetches the one that is on when the picture stops before the first of them', () async {
    final sut = newSut();
    await follow(sut, 4);
    await relay.pieces['x2.ts']!.come();
    await follow(sut, 5, isStuck: true);

    expect(relay.pieces.keys, ['x2.ts', 'x1.ts']);
    await relay.pieces['x1.ts']!.come();
    expect((sut.isReady(_at(5)), sut.findStart(_at(5))), (true, _at(3)));
  });

  test('fetches only as many as there is room for', () async {
    final sut = newSut(count: 1);
    await follow(sut, 6);
    await relay.pieces['x2.ts']!.come();

    expect(sut.isReady(_at(6)), isTrue);
  });

  test('has nothing to wait for at the end of the video', () async {
    final sut = newSut(from: 28);
    await follow(sut, 27);
    await relay.pieces['x9.ts']!.come();

    expect(sut.isReady(_at(27)), isTrue);
  });

  test('has nothing to wait for once one does not come', () async {
    final sut = newSut();
    await follow(sut, 1);

    await relay.pieces['x2.ts']!.fail();

    expect((sut.hasFailed, sut.isReady(_at(1))), (true, true));
  });

  test('says where they are in the list, until the picture is past them', () async {
    final sut = newSut();
    await follow(sut, 6);
    await relay.pieces['x2.ts']!.come();

    expect(sut.write(), stringContainsInOrder(['http://server/a/hls/x/x0.ts', 'http://here/a/hls/x/x2.ts']));
    expect(sut.write(from: _at(8)), isNot(contains('x1.ts')));
    sut.leave(_at(8.9));
    expect(sut.write(), contains('http://here'));
    sut.leave(_at(9.1));
    expect(sut.write(), isNot(contains('http://here')));
    expect((relay.pieces['x2.ts']!.isDropped, sut.received), (true, 100));
  });

  test('gives back one that is only asked for when it is no longer needed', () async {
    final sut = newSut();
    unawaited(follow(sut, 1));

    sut.drop();
    await pumpEventQueue();

    expect(relay.pieces['x2.ts']!.isDropped, isTrue);
  });
}
