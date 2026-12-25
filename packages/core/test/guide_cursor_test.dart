import 'package:core/core.dart';
import 'package:test/test.dart';

import 'live_tv_context.dart';

void main() {
  DateTime at(int hour, [int minute = 0]) => DateTime.utc(2026, 5, 1, hour, minute);

  Map<String, Object?> programme(String id, String channelId, DateTime start, DateTime end) =>
      newProgramme(id, channelId: channelId, start: start, end: end);

  /// It is ten past twelve. The first channel has short programmes, the second long ones, the third none.
  Future<({LiveTvContext ctx, GuideCursor sut})> open({int channels = 3}) async {
    final ctx = LiveTvContext(
      channels: channels,
      answers: {
        'POST /LiveTv/Programs': {
          'Items': [
            programme('a1', 'c0', at(11, 30), at(12, 5)),
            programme('a2', 'c0', at(12, 5), at(12, 30)),
            programme('a3', 'c0', at(12, 30), at(13)),
            programme('a4', 'c0', at(13), at(16)),
            programme('a5', 'c0', at(16), at(20)),
            programme('b1', 'c1', at(11), at(12, 45)),
            programme('b2', 'c1', at(12, 45), at(19)),
          ],
        },
      },
    );
    final sut = GuideCursor(guide: ctx.guide, now: () => ctx.now)..end = DateTime.utc(2026, 5, 4, 12);
    await ctx.guide.channels.value.ensure(0);
    await ctx.guide.load([for (var i = 0; i < channels; i++) 'c$i'], from: at(8), to: at(19));
    return (ctx: ctx, sut: sut);
  }

  String? shown(GuideCursor sut) => sut.cell?.programme?.id;

  test('starts on what is on now', () async {
    final (:ctx, :sut) = await open();

    expect((sut.place.value.start, shown(sut)), (at(12), 'a2'));
    ctx.now = at(12, 31);

    expect(shown(sut), 'a3');
  });

  group('stays on its channel', () {
    void reorder(LiveTvContext ctx, List<int> order) => ctx.server.answers['GET /LiveTv/Channels'] = {
      'Items': [for (final number in order) newChannel(number)],
      'TotalRecordCount': order.length,
    };

    test('when the list is in another order', () async {
      final (:ctx, :sut) = await open();
      sut.moveBy(1);
      reorder(ctx, [2, 0, 1]);

      ctx.guide.reloadChannels();
      await ctx.guide.channels.value.ensure(0);
      await pumpEventQueue();

      expect((sut.place.value.row, sut.channelId), (2, 'c1'));
    });

    test('or near it when it is gone', () async {
      final (:ctx, :sut) = await open();
      sut.moveBy(2);
      reorder(ctx, [0, 1]);

      ctx.guide.reloadChannels();
      await ctx.guide.channels.value.ensure(0);
      await pumpEventQueue();

      expect((sut.place.value.row, sut.channelId), (1, 'c1'));
    });

    test('unless someone moves on before the list is there', () async {
      final (ctx: _, :sut) = await open(channels: 250);
      final searching = sut.goToChannel('c240');

      sut.goToRow(1);
      await searching;

      expect((sut.place.value.row, sut.channelId), (1, 'c1'));
    });

    test('and not on the one before when moving through what is not loaded yet', () async {
      final (:ctx, :sut) = await open(channels: 250);

      sut.goToRow(240);
      await ctx.guide.channels.value.ensure(240);
      await pumpEventQueue();

      expect((sut.place.value.row, sut.channelId), (240, 'c240'));
    });
  });

  test('finds a channel that is not loaded yet, and says when there is none', () async {
    final (ctx: _, :sut) = await open(channels: 250);

    expect(await sut.goToChannel('c230'), isTrue);
    expect(sut.place.value.row, 230);

    expect(await sut.goToChannel('elsewhere'), isFalse);
    expect(sut.place.value.row, 230);
  });

  test('keeps the time while going up and down', () async {
    final (ctx: _, :sut) = await open();
    sut
      ..right()
      ..right();
    expect(shown(sut), 'a4');

    sut.moveBy(1);
    expect(shown(sut), 'b2');
    sut.moveBy(1);
    expect((sut.cell!.programme, sut.cell!.isLoaded), (null, true));
    sut.moveBy(-2);

    expect(shown(sut), 'a4');
  });

  test('stays with what is on now while going down from something that began earlier', () async {
    final (ctx: _, :sut) = await open();
    sut.moveBy(1);
    expect(shown(sut), 'b1');

    sut.moveBy(-1);

    expect(shown(sut), 'a2');
  });

  test('stops at the first and last channel', () async {
    final (ctx: _, :sut) = await open();

    expect(sut.moveBy(-1), isFalse);
    expect(sut.moveBy(50), isTrue);
    expect(sut.place.value.row, 2);
    expect(sut.moveBy(1), isFalse);
  });

  group('sideways', () {
    test('moves the screen only for what does not fit', () async {
      final (ctx: _, :sut) = await open();

      sut.right();
      expect((shown(sut), sut.place.value.start), ('a3', at(12)));
      sut.right();
      expect((shown(sut), sut.place.value.start), ('a4', at(12, 30)));
      sut.right();
      expect((shown(sut), sut.place.value.start), ('a5', at(15, 30)));
      sut.left();

      expect((shown(sut), sut.place.value.start), ('a4', at(13)));
    });

    test('ends on the channel, and comes back from there', () async {
      final (ctx: _, :sut) = await open();
      sut.left();
      expect((shown(sut), sut.place.value.isOnChannel), ('a1', false));

      sut.left();
      expect(sut.place.value.isOnChannel, isTrue);
      sut.left();
      expect(sut.place.value.isOnChannel, isTrue);
      sut.right();

      expect((shown(sut), sut.place.value.isOnChannel), ('a1', false));
    });

    test('does not go past the end of the guide', () async {
      final (ctx: _, :sut) = await open();
      sut
        ..end = at(16)
        ..right()
        ..right();
      expect((shown(sut), sut.place.value.start), ('a4', at(12, 30)));

      sut.right();

      expect(shown(sut), 'a4');
    });

    for (final (name, end) in [('is not known', null), ('is at ten past', DateTime.utc(2026, 5, 1, 16, 10))]) {
      test('stays on the screen when the end of the guide $name', () async {
        final (ctx: _, :sut) = await open();
        sut.end = end;

        for (var i = 0; i < 10; i++) {
          sut.right();
          final start = sut.place.value.start;
          expect(sut.time.isBefore(start), isFalse);
          expect(sut.time.isBefore(start.add(guideSpan)), isTrue);
        }
      });
    }

    test('does nothing before the channels are there', () {
      final ctx = LiveTvContext();
      final sut = GuideCursor(guide: ctx.guide, now: () => ctx.now)..right();

      expect((sut.cell, sut.moveBy(1)), (null, false));
    });
  });

  group('goTo', () {
    test('keeps the time of day all through the year', () async {
      final (:ctx, :sut) = await open();
      ctx.now = DateTime(2026, 1, 1, 20, 10);
      sut
        ..end = DateTime(2027, 2)
        ..goToNow();

      for (var day = 1; day < 365; day++) {
        sut.goTo(sut.onDay(DateTime(2026, 1, 1 + day)));
        final start = sut.place.value.start.toLocal();
        expect((start.day, start.hour), (DateTime(2026, 1, 1 + day).day, 20));
      }
    });

    test('goes no further back than now, nor past the end', () async {
      final (:ctx, :sut) = await open();
      sut.goTo(sut.onDay(DateTime(2026, 5, 3)));
      expect(sut.place.value.time, isNotNull);

      sut.goTo(sut.onDay(ctx.now.toLocal()));
      expect((sut.place.value.start, sut.place.value.time), (at(12), null));
      sut.goTo(sut.onDay(DateTime(2026, 6)));

      expect(sut.place.value.start, DateTime.utc(2026, 5, 4, 9, 30));
    });

    test('goes to an hour of tonight, and to midnight', () async {
      final (:ctx, :sut) = await open();
      final today = ctx.now.toLocal();

      for (final hour in [22, 24]) {
        final time = DateTime(today.year, today.month, today.day, hour);
        sut.goTo(time);
        expect((sut.place.value.start.toLocal(), sut.place.value.time), (time, time.toUtc()));
      }
    });
  });

  group('the view', () {
    Future<GuideCursor> openMany() async => (await open(channels: 20)).sut..fit(rows: 6.5);

    test('has the channel in the middle, but nothing past an end', () async {
      final sut = await openMany();
      expect(sut.top, 0);

      sut.goToRow(10);
      expect(sut.top, 7);
      sut.goToRow(19);

      expect(sut.top, 14);
    });

    test('stays where a hand put it until the highlight would leave it', () async {
      final sut = await openMany();
      sut.moveView(top: 4.6);
      expect((sut.top, sut.place.value.row), (5, 5));

      sut
        ..goToRow(9)
        ..moveBy(1);
      expect((sut.top, sut.place.value.row), (5, 10));
      sut.moveBy(1);

      expect((sut.top, sut.place.value.row), (8, 11));
    });

    test('takes the highlight along at its edges', () async {
      final sut = await openMany();
      sut
        ..goToRow(3)
        ..moveView(top: 8);
      expect(sut.place.value.row, 8);
      sut.moveView(top: 1);
      expect(sut.place.value.row, 6);

      sut.moveView(top: 100);

      expect((sut.top, sut.place.value.row), (14, 14));
    });

    test('goes to the nearest mark in time, never before now or past the end', () async {
      final (ctx: _, :sut) = await open();
      sut.moveView(start: at(13, 16));
      expect((sut.place.value.start, sut.place.value.time, shown(sut)), (at(13, 30), at(13, 30), 'a4'));

      sut.moveView(start: at(3));
      expect((sut.place.value.start, shown(sut)), (at(12), 'a4'));
      sut.moveView(start: DateTime.utc(2026, 6));

      expect(sut.place.value.start, DateTime.utc(2026, 5, 4, 9, 30));
      sut.moveView(start: at(9));
      expect((sut.place.value.start, shown(sut), sut.time), (at(12), 'a4', at(13)));
    });

    test('goes back to what is on now, also as time goes by', () async {
      final (ctx: _, :sut) = await open();

      sut
        ..moveView(start: at(16))
        ..moveView(start: at(12))
        ..left()
        ..left();

      expect((shown(sut), sut.place.value.time), ('a2', null));
    });

    test('past the present keeps up and down at what is in view', () async {
      final (ctx: _, :sut) = await open();
      sut
        ..moveBy(1)
        ..moveView(start: at(12, 30));
      expect((shown(sut), sut.place.value.time), ('b1', at(12, 30)));

      sut.moveBy(-1);
      expect(shown(sut), 'a3');
      sut
        ..moveBy(1)
        ..moveView(start: at(12))
        ..moveBy(-1);

      expect((shown(sut), sut.place.value.time), ('a2', null));
    });

    test('keeps the highlight in it when fewer channels fit', () async {
      final sut = await openMany();
      sut
        ..point(5)
        ..fit(rows: 6.1);
      expect((sut.top, sut.place.value.row), (0, 5));

      sut.fit(rows: 4.5);
      expect((sut.top, sut.place.value.row), (3, 5));
      sut
        ..point(7)
        ..fit(rows: 4.5);

      expect((sut.top, sut.place.value.row), (3, 7), reason: 'the size is the same, so nothing moves');
    });

    test('shows as much time as there is room for, and keeps what someone is on in it', () async {
      final (ctx: _, :sut) = await open();
      sut
        ..end = at(18)
        ..moveView(start: at(15, 30))
        ..right();
      expect((shown(sut), sut.place.value.start), ('a5', at(15, 30)));

      sut.fit(rows: 3, span: const Duration(hours: 4));
      expect((shown(sut), sut.place.value.start), ('a5', at(14)));
      sut.fit(rows: 3, span: const Duration(hours: 1));

      expect((shown(sut), sut.place.value.start), ('a5', at(15, 30)));
      sut
        ..fit(rows: 3, span: const Duration(hours: 4))
        ..point(0)
        ..fit(rows: 3, span: const Duration(hours: 1));

      expect(sut.place.value.start, at(14), reason: 'the channel itself is always in view');
    });

    test('stays when it has another size, and takes a highlight along that nobody sees', () async {
      final sut = await openMany();
      sut
        ..moveView(top: 4)
        ..point(8, time: at(13, 30))
        ..fit(rows: 3.5, span: const Duration(hours: 1), isHighlit: false);
      expect((sut.top, sut.place.value.start), (4, at(12)));
      expect((sut.place.value.row, sut.time.isBefore(at(13))), (6, true));

      sut.fit(rows: 6.5, span: guideSpan, isHighlit: false);

      expect((sut.top, sut.place.value.start), (4, at(12)));
    });

    test('keeps the channel in the middle that no hand has moved away from there', () async {
      final sut = await openMany();
      sut
        ..goToRow(10)
        ..fit(rows: 3.5, isHighlit: false);
      expect(sut.top, 9);

      sut.fit(rows: 6.5, isHighlit: false);

      expect(sut.top, 7);
    });
  });

  group('a hand', () {
    test('points at a programme or a channel, and the view stays', () async {
      final (ctx: _, :sut) = await open(channels: 20);
      sut
        ..fit(rows: 2.5)
        ..goToRow(5);
      expect(sut.top, 4);

      sut.point(6, time: at(12, 20));
      expect((sut.top, sut.place.value.row, sut.place.value.time), (4, 6, null));
      sut.point(4);
      expect((sut.top, sut.place.value.row, sut.place.value.isOnChannel), (4, 4, true));
      sut.point(4, time: at(14));

      expect((sut.top, sut.place.value.isOnChannel), (4, false));
    });

    test('that stays on one programme changes nothing', () async {
      final (ctx: _, :sut) = await open();
      sut.point(0, time: at(13, 10));
      final before = sut.place.value;
      expect((shown(sut), before.time), ('a4', at(13)));

      sut.point(0, time: at(15, 50));

      expect(sut.place.value, same(before));
    });

    test('points at a channel that is not loaded yet', () async {
      final (ctx: _, :sut) = await open(channels: 250);

      sut.point(240, time: at(13, 10));

      expect((sut.place.value.row, sut.place.value.time, sut.cell), (240, at(13, 10), null));
    });
  });

  test('goes on while the end of the guide is not known', () async {
    final (ctx: _, :sut) = await open();
    sut
      ..end = null
      ..right()
      ..right()
      ..right();

    expect((shown(sut), sut.place.value.start), ('a5', at(15, 30)));
  });

  test('lists the days up to the last one with a guide', () async {
    final (:ctx, :sut) = await open();
    ctx.now = DateTime(2026, 5, 1, 12);
    sut.end = DateTime(2026, 5, 4, 1);

    expect(sut.days, [for (var day = 1; day <= 4; day++) DateTime(2026, 5, day)]);
    sut.end = null;
    expect(sut.days, [DateTime(2026, 5), DateTime(2026, 5, 2)]);
  });

  group('tick', () {
    test('lets go of what is over', () async {
      final (:ctx, :sut) = await open();
      sut
        ..left()
        ..tick();
      expect((sut.place.value.start, shown(sut)), (at(12), 'a1'));

      ctx.now = at(12, 40);
      sut.tick();

      expect((sut.place.value.start, shown(sut)), (at(12, 30), 'a3'));
    });

    test('leaves someone alone who looks at later', () async {
      final (:ctx, :sut) = await open();
      sut.goTo(sut.onDay(DateTime(2026, 5, 3)));
      final before = sut.place.value;

      ctx.now = at(13);
      sut.tick();

      expect(sut.place.value, same(before));
    });
  });
}
