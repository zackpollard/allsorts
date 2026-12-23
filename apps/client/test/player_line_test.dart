import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player_videohole/video_player_platform_interface.dart';

/// Made here, because a function takes along everything around the place where it is written.
abstract final class _Calls {
  static int _count = 0;

  static int Function() count() =>
      () => ++_count;

  static String Function() wait(Duration time) => () {
    sleep(time);
    return 'waited';
  };

  static int Function() fail() =>
      () => throw const FormatException('no');
}

void main() {
  const long = Duration(milliseconds: 400);
  late PlayerLine sut;
  late List<String> slow;
  setUp(() {
    slow = [];
    PlayerLine.onSlowCall = (name, time) => slow.add(name);
    sut = PlayerLine();
    addTearDown(() => PlayerLine.onSlowCall = null);
  });

  test('leaves the one who asks alone while a call takes long', () async {
    var isOver = false;
    final call = sut.run('jump', _Calls.wait(long)).whenComplete(() => isOver = true);

    await Future<void>.delayed(long ~/ 8);
    expect(isOver, isFalse);
    expect(await call, 'waited');
    await sut.close();
  });

  test('makes the calls in the order they were asked for', () async {
    final done = <String>[];
    await [
      sut.run('jump', _Calls.wait(long ~/ 4)).then((_) => done.add('jump')),
      sut.run('count', _Calls.count()).then((count) => done.add('count $count')),
      sut.run('count', _Calls.count()).then((count) => done.add('count $count')),
    ].wait;

    expect(done, ['jump', 'count 1', 'count 2']);
    await sut.close();
  });

  test('tells of the calls that take long, and of no others', () async {
    await sut.run('jump', _Calls.wait(long));
    await sut.run('count', _Calls.count());

    expect(slow, ['jump']);
    await sut.close();
  });

  test('goes on after a call that fails', () async {
    await expectLater(
      sut.run('fail', _Calls.fail()),
      throwsA(isA<PlatformException>().having((error) => error.message, 'message', contains('FormatException: no'))),
    );

    expect(await sut.run('count', _Calls.count()), 1);
    await sut.close();
  });

  test('finishes what was asked for before it closes, and takes nothing more', () async {
    final before = sut.run('count', _Calls.count());
    final closing = sut.close();

    await expectLater(sut.run('count', _Calls.count()), throwsA(isA<PlatformException>()));
    expect(await before, 1);
    await closing;
  });

  test('of one player does not wait for that of another', () async {
    final other = PlayerLine();
    final done = <String>[];
    await [
      sut.run('jump', _Calls.wait(long)).then((_) => done.add('jump')),
      other.run('count', _Calls.count()).then((_) => done.add('other')),
    ].wait;

    expect(done, ['other', 'jump']);
    await sut.close();
    await other.close();
  });
}
