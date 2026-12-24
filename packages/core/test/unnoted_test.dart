import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'playback_test.dart' as playback show TestContext;
import 'queue_player_test.dart' show TestContext, newItem;

const _minute = Duration(minutes: 1);
const _marks = {
  'PlaybackPositionTicks': 400,
  'PlayCount': 2,
  'Played': true,
  'LastPlayedDate': '2026-01-05T03:04:05.000Z',
};

void main() {
  group('playing without a note', () {
    playback.TestContext newContext({bool isDirect = true}) {
      final ctx = playback.TestContext(isDirect: isDirect);
      ctx.server.answers.addAll({
        'POST /Sessions/Playing/Ping': 204,
        'DELETE /UserPlayedItems/item1': <String, Object?>{},
        'POST /UserItems/item1/UserData': <String, Object?>{},
      });
      return ctx;
    }

    Iterable<String> told(playback.TestContext ctx) =>
        ctx.server.changes.where((change) => !change.contains('/PlaybackInfo'));

    BaseItemDto withMarks(BaseItemDto item, Map<String, Object?> marks) =>
        BaseItemDto({...item.json, 'UserData': marks});

    test('says nothing at all of a file that the player reads by itself', () async {
      final ctx = newContext()..sut.isUnnoted.value = true;

      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);
      await ctx.sut.pause();
      await ctx.sut.stop();

      expect(told(ctx), isEmpty);
      expect(ctx.stops, 0);
    });

    test('keeps a conversion alive, also while paused, and gives it back without naming the title', () async {
      final ctx = newContext(isDirect: false)..sut.isUnnoted.value = true;

      await ctx.sut.start(ctx.item);
      await ctx.advance(progressReportInterval);
      await ctx.sut.pause();
      await ctx.advance(progressReportInterval, isMoving: false);
      final pings = ctx.server.to('/Sessions/Playing/Ping').toList();
      await ctx.sut.stop();
      await ctx.sut.reported;

      expect(pings, hasLength(4));
      expect(pings.first.uri.queryParameters, {'playSessionId': 'session1'});
      expect(told(ctx).toSet(), {'POST /Sessions/Playing/Ping', 'DELETE /Videos/ActiveEncodings'});
    });

    test('gives back what never came to play', () async {
      final ctx = newContext(isDirect: false)..sut.isUnnoted.value = true;
      ctx.player.failures.addAll(['no', 'no', 'no']);

      await ctx.sut.start(ctx.item);
      await ctx.sut.reported;

      expect(told(ctx).toSet(), {'DELETE /Videos/ActiveEncodings'});
    });

    test('takes back what was noted of this title before, and leaves the conversion running', () async {
      final ctx = newContext(isDirect: false);
      await ctx.sut.start(withMarks(ctx.item, _marks));
      await ctx.advance(_minute);

      ctx.sut.isUnnoted.value = true;
      ctx.sut.report();
      await ctx.settle();

      expect(ctx.bodies('/Sessions/Playing/Stopped').single, {'ItemId': 'item1', 'Failed': true});
      expect(ctx.server.to('/UserItems/item1/UserData').single.body, _marks);
      expect(ctx.server.to('/UserPlayedItems/item1'), isEmpty);
      expect(ctx.server.to('/Sessions/Playing/Ping'), hasLength(1));
      expect(ctx.stops, 1, reason: 'the lists on screen have to change');
    });

    test('makes the server forget the day of a title nobody had played', () async {
      final ctx = newContext();
      await ctx.sut.start(withMarks(ctx.item, const {'PlaybackPositionTicks': 0, 'PlayCount': 0, 'Played': false}));

      ctx.sut.isUnnoted.value = true;
      ctx.sut.report();
      await ctx.settle();

      expect(told(ctx).skip(1), [
        'POST /Sessions/Playing/Stopped',
        'DELETE /UserPlayedItems/item1',
        'POST /UserItems/item1/UserData',
      ]);
    });

    test('takes back again what the server did not hear of', () async {
      final ctx = newContext();
      await ctx.sut.start(withMarks(ctx.item, _marks));
      ctx.server.answers['POST /UserItems/item1/UserData'] = const ServerUnreachable('');
      ctx.sut.isUnnoted.value = true;
      ctx.sut.report();
      await ctx.settle();
      ctx.server.answers['POST /UserItems/item1/UserData'] = <String, Object?>{};

      await ctx.sut.stop();
      await ctx.sut.reported;

      expect(ctx.server.to('/UserItems/item1/UserData'), hasLength(2));
    });

    for (final (name, close) in <(String, Future<void> Function(playback.TestContext ctx))>[
      ('the app was hidden', (ctx) => ctx.sut.suspend()),
      (
        'the server had gone away',
        (ctx) async {
          ctx.server.answers['POST /Items/item1/PlaybackInfo'] = const ServerUnreachable('');
          await ctx.sut.setMaxBitrate(4000000);
          expect(ctx.sut.state.value.problem, PlaybackProblem.serverUnreachable);
        },
      ),
    ]) {
      test('takes back what was noted before $name, at once', () async {
        final ctx = newContext();
        final answer = ctx.server.answers['POST /Items/item1/PlaybackInfo'];
        await ctx.sut.start(withMarks(ctx.item, _marks));
        await ctx.advance(_minute);
        await close(ctx);

        ctx.sut.isUnnoted.value = true;
        ctx.sut.report();
        await ctx.settle();
        expect(ctx.bodies('/UserItems/item1/UserData'), [_marks]);
        ctx.server.answers['POST /Items/item1/PlaybackInfo'] = answer;
        await (ctx.phase == PlaybackPhase.paused ? ctx.sut.play() : ctx.sut.retry());
        await ctx.advance(_minute);
        await ctx.sut.stop();
        await ctx.sut.reported;

        expect(ctx.phase, PlaybackPhase.stopped);
        expect(told(ctx).toList().reversed.take(2), [
          'POST /UserItems/item1/UserData',
          'POST /Sessions/Playing/Stopped',
        ], reason: 'the server showed nothing any more that had to be ended once more, and hears nothing new');
        expect(ctx.bodies('/Sessions/Playing/Stopped').single['PositionTicks'], _minute.inTicks);
      });
    }

    test('takes back at the end what the server did not hear of while nothing was open', () async {
      final ctx = newContext();
      await ctx.sut.start(withMarks(ctx.item, _marks));
      await ctx.sut.suspend();
      ctx.server.answers['POST /UserItems/item1/UserData'] = const ServerUnreachable('');
      ctx.sut.isUnnoted.value = true;
      ctx.sut.report();
      await ctx.settle();
      ctx.server.answers['POST /UserItems/item1/UserData'] = <String, Object?>{};

      await ctx.sut.stop();
      await ctx.sut.reported;

      expect(ctx.server.to('/UserItems/item1/UserData'), hasLength(2));
    });

    for (final (name, end) in <(String, Future<void> Function(Playback sut))>[
      ('stopped', (sut) => sut.stop()),
      ('watched to its end', (sut) => sut.finish()),
      ('left for another', (sut) => sut.start(const BaseItemDto({'Id': 'item2'}))),
    ]) {
      test('leaves the marks of a title that was $name before', () async {
        final ctx = newContext();
        await ctx.sut.start(withMarks(ctx.item, _marks));
        await ctx.advance(_minute);
        await end(ctx.sut);

        ctx.sut.isUnnoted.value = true;
        ctx.sut.report();
        await ctx.sut.start(ctx.item);
        await ctx.settle();

        expect(ctx.server.to('/UserItems/item1/UserData'), isEmpty);
        expect(ctx.bodies('/Sessions/Playing/Stopped'), hasLength(1));
      });
    }

    test('leaves the marks of a film in several versions, which are not all known', () async {
      final ctx = newContext();
      final sources = ctx.item.json['MediaSources']! as List<Object?>;
      await ctx.sut.start(
        BaseItemDto({
          ...ctx.item.json,
          'UserData': _marks,
          'MediaSources': [
            ...sources,
            {...sources.single! as Map<String, Object?>, 'Id': 'other'},
          ],
        }),
      );

      ctx.sut.isUnnoted.value = true;
      ctx.sut.report();
      await ctx.settle();

      expect(ctx.bodies('/Sessions/Playing/Stopped'), hasLength(1));
      expect(ctx.server.to('/UserItems/item1/UserData'), isEmpty);
    });

    test('notes again from where it is when it is switched off', () async {
      final ctx = newContext()..sut.isUnnoted.value = true;
      await ctx.sut.start(ctx.item);
      await ctx.advance(_minute);

      ctx.sut.isUnnoted.value = false;
      ctx.sut.report();
      await ctx.advance(progressReportInterval);
      await ctx.sut.stop();
      await ctx.sut.reported;

      expect(told(ctx), [
        'POST /Sessions/Playing',
        'POST /Sessions/Playing/Progress',
        'POST /Sessions/Playing/Stopped',
      ]);
      expect(ctx.bodies('/Sessions/Playing').single['PositionTicks'], _minute.inTicks);
    });
  });

  group('a player that notes nothing', () {
    Future<TestContext> play({required bool isUnnoted}) async {
      final ctx = TestContext()..sut.isUnnoted.value = isUnnoted;
      await ctx.sut.play(BaseItemDto(newItem('e1')));
      await ctx.playUpTo(_minute);
      return ctx;
    }

    test('tells the server at once when it is switched on', () async {
      final ctx = await play(isUnnoted: false);

      ctx.sut.isUnnoted.value = true;
      await pumpEventQueue();

      expect(ctx.server.to('/Sessions/Playing/Stopped'), hasLength(1));
    });

    test('leaves the pages where they are, and forgets what was chosen for the series', () async {
      final ctx = await play(isUnnoted: true);

      await ctx.sut.selectSubtitle(null);
      await ctx.sut.stop();

      expect(ctx.sut.lastPlayed.value, isNull);
      expect(ctx.person.tracksOfSeries('s1').toJson(), isEmpty);
    });

    test('goes on with the next episode in the same way', () async {
      final ctx = await play(isUnnoted: true);

      await ctx.sut.next();
      await pumpEventQueue();

      expect(ctx.playing, 'e2');
      expect(ctx.server.changes.where((change) => change.contains('/Sessions/')), isEmpty);
    });

    for (final (name, away, isPlaying, isOver) in [
      ('is over for whoever comes back much later', visitLimit, false, true),
      ('goes on for someone who was away for a moment', visitLimit - _minute, false, false),
      ('goes on with what was left halfway', visitLimit, true, false),
    ]) {
      test(name, () async {
        final ctx = await play(isUnnoted: true);
        if (!isPlaying) {
          await ctx.sut.stop();
        }

        await ctx.sut.suspend();
        ctx.now = ctx.now.add(away);
        ctx.sut.resume();

        expect(ctx.sut.isUnnoted.value, !isOver);
      });
    }

    group('while music may go on out of sight', () {
      final others = [BaseItemDto(newItem('e2'))];

      /// Someone puts the app away with a title still open.
      Future<TestContext> leave() async {
        final ctx = await play(isUnnoted: true);
        ctx.sut.leave();
        return ctx;
      }

      test('is over when what went on has ended by the time someone is back', () async {
        final ctx = await leave();
        ctx.now = ctx.now.add(visitLimit);
        await ctx.sut.stop();
        expect(ctx.sut.isUnnoted.value, isTrue);

        ctx.sut.resume();

        expect(ctx.sut.isUnnoted.value, isFalse);
      });

      test('goes on when that still plays', () async {
        final ctx = await leave();
        ctx.now = ctx.now.add(visitLimit);

        ctx.sut.resume();

        expect(ctx.sut.isUnnoted.value, isTrue);
      });

      test('counts all the time away, also around something else that was asked for', () async {
        final ctx = await leave();
        await ctx.sut.stop();
        await ctx.sut.suspend();
        ctx.now = ctx.now.add(visitLimit - _minute);
        final starting = ctx.sut.playAll(others);
        ctx.sut.resume(isSeen: false);
        await starting;
        await ctx.sut.stop();
        expect(ctx.sut.isUnnoted.value, isTrue);

        ctx.now = ctx.now.add(_minute);
        ctx.sut.resume();

        expect(ctx.sut.isUnnoted.value, isFalse);
      });

      test('is over for what is asked for much later', () async {
        final ctx = await leave();
        await ctx.sut.stop();
        ctx.now = ctx.now.add(visitLimit);

        await ctx.sut.playAll(others);
        await pumpEventQueue();

        expect(ctx.sut.isUnnoted.value, isFalse);
        expect(ctx.server.to('/Sessions/Playing').map((request) => (request.body! as Map)['ItemId']), ['e2']);
      });

      test('goes on when something else is asked for much later, but the last title is still open', () async {
        final ctx = await leave();
        ctx.now = ctx.now.add(visitLimit);

        ctx.sut.ask();

        expect(ctx.sut.isUnnoted.value, isTrue);
      });

      test('starts to count anew once someone was back', () async {
        final ctx = await leave();
        ctx.now = ctx.now.add(visitLimit);
        ctx.sut.resume();
        ctx.sut.leave();
        await ctx.sut.stop();

        ctx.now = ctx.now.add(visitLimit - _minute);
        ctx.sut.resume();

        expect(ctx.sut.isUnnoted.value, isTrue);
      });
    });
  });
}
