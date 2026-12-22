import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'queue_player_test.dart' show TestContext, newItem;

void main() {
  LastPlayed? describe(TestContext ctx) => ctx.sut.lastPlayed.value;

  group('when playing stops', () {
    test('goes on with the episode that was left halfway, where it was', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.playUpTo(const Duration(minutes: 5));

      await ctx.sut.stop();

      final last = describe(ctx)!;
      expect((last.item.id, last.upNext?.id, last.position), ('e1', 'e1', const Duration(minutes: 5)));
    });

    test('goes on with the next one when only the credits were left', () async {
      final ctx = TestContext();
      ctx.server.answers['GET /Shows/s1/Episodes'] = {
        'Items': [
          newItem('e1'),
          {
            ...newItem('e2'),
            'UserData': {'PlaybackPositionTicks': const Duration(minutes: 3).inTicks},
          },
        ],
      };
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.playUpTo(const Duration(minutes: 19));

      await ctx.sut.stop();

      final last = describe(ctx)!;
      expect((last.item.id, last.upNext?.id, last.position), ('e1', 'e2', const Duration(minutes: 3)));
    });

    test('goes on with the one that was announced', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.finishItem();
      expect(ctx.phase, QueuePhase.upNext);

      await ctx.sut.stop();

      expect((describe(ctx)!.item.id, describe(ctx)!.upNext?.id), ('e1', 'e2'));
    });

    test('knows of everything that played before', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.finishItem();
      await ctx.sut.next();
      await ctx.finishItem();

      await ctx.sut.stop();

      expect(describe(ctx)!.upNext?.id, 'e3');
      expect(describe(ctx)!.played, {'e1', 'e2'});
    });

    test('has nothing to go on with after the last one', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e3')));
      ctx.sut.queue.keepCurrent();

      await ctx.finishItem();

      expect(ctx.phase, QueuePhase.idle);
      expect((describe(ctx)!.item.id, describe(ctx)!.upNext), ('e3', null));
    });

    test('goes on with one that had not started yet', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.finishItem();
      ctx.server.answers['GET /Items/e2'] = Completer<Object?>();
      unawaited(ctx.sut.next());
      await pumpEventQueue();

      await ctx.sut.stop();

      final last = describe(ctx)!;
      expect((last.item.id, last.upNext?.id, last.position), ('e2', 'e2', Duration.zero));
    });

    test('stays known when stopped once more', () async {
      final ctx = TestContext();
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.sut.stop();
      final last = describe(ctx);

      await ctx.sut.stop();

      expect(describe(ctx), same(last));
    });
  });

  BaseItemDto item(String id) => BaseItemDto({'Id': id});

  test('only what was played is followed by what comes next', () {
    final sut = LastPlayed(item: item('e2'), upNext: item('e3'), played: const {'e1', 'e2'});

    expect((sut.heirOf('e1'), sut.heirOf('e2'), sut.heirOf('m1')), ('e3', 'e3', null));
  });

  group('placeIn', () {
    final sut = LastPlayed(item: item('e2'), upNext: item('e3'));

    for (final (reason, ids, place) in [
      ('is at what comes next', ['e1', 'e2', 'e3'], 2),
      ('is at what was played last, where the next one is missing', ['e1', 'e2'], 1),
      ('is nowhere in a list with neither', ['e1'], null),
    ]) {
      test(reason, () => expect(sut.placeIn([...ids.map(item)]), place));
    }
  });
}
