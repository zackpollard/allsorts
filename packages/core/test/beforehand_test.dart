import 'dart:async';

import 'package:core/core.dart';
import 'package:core/src/beforehand.dart';
import 'package:test/test.dart';

class TestContext {
  var now = DateTime(2026);
  var asked = 0;
  late final sut = Beforehand<String, int>(now: () => now);

  Future<int> ask() async => ++asked;

  Future<int> fail() async => throw const FormatException();
}

void main() {
  group('Beforehand', () {
    test('has the answer ready, once', () async {
      final ctx = TestContext();
      await ctx.sut.ask('a', ctx.ask);
      await ctx.sut.ask('a', ctx.ask);

      expect(ctx.asked, 1);
      expect(await ctx.sut.take('a', ctx.ask), 1);
      expect(await ctx.sut.take('a', ctx.ask), 2);
    });

    test('hands over a question that is still on its way', () async {
      final ctx = TestContext();
      final held = Completer<int>();
      unawaited(ctx.sut.ask('a', () => held.future));

      final answer = ctx.sut.take('a', ctx.ask);
      held.complete(7);

      expect(await answer, 7);
      expect(ctx.asked, 0);
    });

    test('has nothing for another question, and keeps nothing for it', () async {
      final ctx = TestContext();
      await ctx.sut.ask('a', ctx.ask);

      expect(await ctx.sut.take('b', ctx.ask), 2);
      expect(await ctx.sut.take('a', ctx.ask), 3);
    });

    test('forgets an answer that nobody wanted in time', () async {
      final ctx = TestContext();
      await ctx.sut.ask('a', ctx.ask);

      ctx.now = ctx.now.add(earlyAnswerLifetime);

      expect(await ctx.sut.take('a', ctx.ask), 2);
    });

    test('does not count on an answer that is long in coming', () async {
      final ctx = TestContext();
      unawaited(ctx.sut.ask('a', () => Completer<int>().future));

      ctx.now = ctx.now.add(addressDoubtDelay);

      expect(await ctx.sut.take('a', ctx.ask), 1);
    });

    test('asks again after a failure, and tells one that comes while someone waits', () async {
      final ctx = TestContext();
      await expectLater(ctx.sut.ask('a', ctx.fail), throwsFormatException);
      expect(await ctx.sut.take('a', ctx.ask), 1);

      final held = Completer<int>();
      ctx.sut.ask('a', () => held.future).ignore();
      final answer = ctx.sut.take('a', ctx.ask);
      held.completeError(const FormatException());

      await expectLater(answer, throwsFormatException);
    });

    test('keeps the newer question when the older one fails', () async {
      final ctx = TestContext();
      final held = Completer<int>();
      ctx.sut.ask('a', () => held.future).ignore();
      await ctx.sut.ask('b', ctx.ask);

      held.completeError(const FormatException());
      await pumpEventQueue();

      expect(await ctx.sut.take('b', ctx.ask), 1);
    });
  });
}
