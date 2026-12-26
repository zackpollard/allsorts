import 'dart:async';

import 'package:client/platform/shared/player_calls.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late PlayerCalls sut;

  setUp(() => sut = PlayerCalls());

  final isClosed = throwsA(isA<PlayerException>().having((error) => error.reason, 'reason', 'Closed'));

  test('keeps nothing of what was answered, however long a video plays', () async {
    for (var time = 0; time < 1000; time++) {
      expect(await sut.run(() async => time), time);
    }
    await expectLater(sut.run<void>(() async => throw const PlayerException('No')), throwsA(isA<PlayerException>()));
    expect(() => sut.run<void>(() => throw StateError('No')), throwsStateError);
    await pumpEventQueue();

    expect(sut.waiting, 0);
  });

  test('ends every wait once it is closed, and hears no answer after that', () async {
    final late = Completer<int>();
    final wrong = Completer<int>();
    final failing = [
      expectLater(sut.run(() => late.future), isClosed),
      expectLater(sut.run(() => wrong.future), isClosed),
    ];

    sut.close();
    late.complete(1);
    wrong.completeError(StateError('No'));
    await failing.wait;

    expect(sut.waiting, 0);
  });

  test('asks for nothing more once it is closed', () async {
    sut.close();
    var hasAsked = false;

    await expectLater(sut.run(() async => hasAsked = true), isClosed);
    expect(hasAsked, isFalse);
    expect(sut.isClosed, isTrue);
  });
}
