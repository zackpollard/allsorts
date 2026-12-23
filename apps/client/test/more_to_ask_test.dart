import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'outside_server.dart';
import 'seerr_server.dart';

/// Of three seasons elsewhere the library has the first.
const _series = <String, Object?>{
  'Id': 'series',
  'Name': 'Harbour Lights',
  'Type': 'Series',
  'ProviderIds': {'Tmdb': '12'},
};
const _season = <String, Object?>{'Id': 'season1', 'Name': 'Season 1', 'Type': 'Season', 'IndexNumber': 1};

final _ownSeries = <String, Object?>{
  'GET /Items/series': _series,
  'GET /Shows/series/Seasons': newPage([_season]),
  'GET /Shows/series/Episodes': newPage([
    {...newFilm(1), 'Id': 'e1', 'Name': 'Arrival', 'Type': 'Episode', 'SeriesId': 'series', 'SeasonId': 'season1'},
  ]),
};

final _film = newFilm(
  1,
  extra: const {
    'ProviderIds': {'Tmdb': '11'},
  },
);

/// The page of the series, with the remote on its first season.
Future<TestContext> _openSeries(
  WidgetTester tester,
  OutsideServer server, {
  Map<String, Object?> more = const {},
}) async {
  final ctx = await openOutside(tester, server, item: const BaseItemDto(_series), answers: {..._ownSeries, ...more});
  await ctx.press([down]);
  expect(ctx.isHighlighted('Season 1'), isTrue);
  return ctx;
}

void main() {
  group('after the seasons that are here', () {
    testWidgets('come those that can be asked for, in their window', (tester) async {
      final server = OutsideServer();
      final ctx = await _openSeries(tester, server);

      await ctx.press([right]);
      expect(ctx.isHighlighted('2 more seasons'), isTrue);
      // Nothing is behind it, so the episodes stay.
      expect(find.text('Arrival'), findsWidgets);
      await ctx.press([select]);
      expect(find.text('Which seasons?'), findsOneWidget);
      expect(find.text('In your library'), findsOneWidget);
      await ctx.press([select, right, select]);

      expect(server.sent, [
        {
          'mediaType': 'tv',
          'mediaId': 12,
          'is4k': false,
          'seasons': [2, 3],
        },
      ]);
      expect(find.text('Requested. It has to be approved first'), findsOneWidget);
      expect(ctx.isHighlighted('Seasons 2–3 · Requested'), isTrue);
      await ctx.finish();
    });

    testWidgets('is one question when it is only one', (tester) async {
      final server = OutsideServer(seasonCount: 2);
      final ctx = await _openSeries(tester, server);

      await ctx.press([right]);
      expect(ctx.isHighlighted('1 more season'), isTrue);
      await ctx.press([select]);
      expect(find.text('Request Season 2 of Harbour Lights?'), findsOneWidget);
      await ctx.press([select]);

      expect(server.sent, hasLength(1));
      expect(ctx.isHighlighted('Season 2 · Requested'), isTrue);
      await ctx.finish();
    });

    testWidgets('are requested also when Back ended the wait for the answer', (tester) async {
      final server = OutsideServer(seasonCount: 2);
      final ctx = await _openSeries(tester, server);
      final answer = Completer<Object?>();
      ctx.server.answers['POST /api/v1/request'] = answer;

      await ctx.press([right, select, select]);
      await ctx.back();
      expect(ctx.isHighlighted('1 more season'), isTrue);
      server.series = newMedia(
        2,
        requests: [
          newRequestAnswer(1, seasons: [2]),
        ],
      );
      answer.complete(newRequestAnswer(1, seasons: [2]));
      await ctx.settle();

      expect(find.text('Requested. It has to be approved first'), findsOneWidget);
      expect(ctx.isHighlighted('Season 2 · Requested'), isTrue);
      await ctx.finish();
    });

    testWidgets("is one's own request, which can be taken back", (tester) async {
      final server = OutsideServer(
        series: newMedia(
          2,
          requests: [
            newRequestAnswer(1, seasons: [2, 3]),
          ],
        ),
      );
      final ctx = await _openSeries(tester, server);

      await ctx.press([right, select]);
      expect(find.text('Take back your request for Harbour Lights?'), findsOneWidget);
      await ctx.press([right, select]);

      expect(ctx.askedSeerr, contains('DELETE /request/7'));
      expect(ctx.isHighlighted('2 more seasons'), isTrue);
      await ctx.finish();
    });

    testWidgets('is what is on its way, before what waits', (tester) async {
      final server = OutsideServer(
        series: newMedia(
          3,
          requests: [
            newRequestAnswer(1, seasons: [3]),
            newRequestAnswer(2, askerId: 2, seasons: [2]),
          ],
          downloads: [
            {
              ...halfThere,
              'episode': {'seasonNumber': 2},
            },
          ],
        ),
      );
      final ctx = await _openSeries(tester, server);

      await ctx.press([right]);
      expect(ctx.isHighlighted('Season 2 · On its way'), isTrue);
      await ctx.press([select]);

      // The one that waits is about another season.
      expect(find.text('Take back your request for Harbour Lights?'), findsNothing);
      expect(find.text('Which seasons?'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is nothing when all of them are here', (tester) async {
      final ctx = await _openSeries(tester, OutsideServer(seasonCount: 1));

      expect(find.textContaining('more season'), findsNothing);
      await ctx.finish();
    });

    testWidgets('is nothing for someone who may not ask', (tester) async {
      final ctx = await _openSeries(tester, OutsideServer(permissions: 0));

      expect(find.textContaining('more season'), findsNothing);
      await ctx.finish();
    });

    testWidgets('is nothing without an answer', (tester) async {
      final ctx = await _openSeries(tester, OutsideServer(), more: const {'GET /api/v1/tv/12': ServerUnreachable('')});

      expect(find.textContaining('more season'), findsNothing);
      expect(find.text('Arrival'), findsWidgets);
      await ctx.finish();
    });

    testWidgets('is all there is for a series without any here', (tester) async {
      final ctx = await openOutside(
        tester,
        OutsideServer(),
        item: const BaseItemDto(_series),
        answers: {
          ..._ownSeries,
          'GET /Shows/series/Seasons': newPage(const []),
          'GET /Shows/series/Episodes': newPage(const []),
        },
      );

      await ctx.press([down, select]);

      expect(find.byType(ItemCard), findsNothing);
      expect(find.text('Which seasons?'), findsOneWidget);
      await ctx.finish();
    });
  });

  testWidgets('nobody is asked about a series before its page is there, or without a connection', (tester) async {
    final ctx = TestContext(tester, {
      ...OutsideServer().answers,
      ..._ownSeries,
      'GET /Shows/series/Seasons': const ServerUnreachable(''),
    });
    await ctx.connectSeerr();
    await ctx.start();
    await ctx.openPage(const BaseItemDto(_series));
    expect(ctx.askedSeerr, isNot(contains('GET /tv/12')));

    ctx.server.answers['GET /Shows/series/Seasons'] = _ownSeries['GET /Shows/series/Seasons'];
    await tester.pump(retryDelay);
    await ctx.settle();
    expect(find.text('2 more seasons'), findsOneWidget);

    await ctx.session.seerr.disconnect();
    await ctx.settle();
    expect(find.text('2 more seasons'), findsNothing);
    final asked = ctx.askedSeerr.length;
    ctx.session.library.markChanged();
    await ctx.settle();
    expect(ctx.askedSeerr, hasLength(asked));
    await ctx.finish();
  });

  group('the menu of a film', () {
    const has4k = {'movie4kEnabled': true};
    const mayAsk4k = 32 + 2048;

    Future<TestContext> openMenu(WidgetTester tester, OutsideServer server) async {
      final ctx = await openOutside(tester, server, item: BaseItemDto(_film), answers: {'GET /Items/m1': _film});
      await ctx.press([for (var i = 0; i < 8; i++) right]);
      expect(ctx.isHighlighted('More'), isTrue);
      await ctx.press([select]);
      return ctx;
    }

    testWidgets('has it in 4K, and what became of that', (tester) async {
      final server = OutsideServer(
        permissions: mayAsk4k,
        settings: has4k,
        film: newMedia(5, serverId: 'm1'),
      );
      final ctx = await openMenu(tester, server);

      await ctx.choose('Request in 4K');

      expect(server.sent, [
        {'mediaType': 'movie', 'mediaId': 11, 'is4k': true},
      ]);
      expect(find.text('Requested. It has to be approved first'), findsOneWidget);
      expect(ctx.isHighlighted('More'), isTrue);

      await ctx.press([select]);
      expect(find.text('Request in 4K'), findsNothing);
      await ctx.choose('Take back the request');
      expect(find.text('Take back your request for Low Tide?'), findsOneWidget);
      await ctx.press([right, select]);

      expect(ctx.askedSeerr, contains('DELETE /request/7'));
      await ctx.finish();
    });

    testWidgets('asks first when nobody has to approve it', (tester) async {
      final server = OutsideServer(
        permissions: mayAsk4k + 32768,
        settings: has4k,
        film: newMedia(5, serverId: 'm1'),
      );
      final ctx = await openMenu(tester, server);

      await ctx.choose('Request in 4K');

      expect(find.text('Request Low Tide?'), findsOneWidget);
      expect(find.text('Request'), findsNothing);
      expect(server.sent, isEmpty);
      await ctx.press([select]);
      expect(server.sent, hasLength(1));
      await ctx.finish();
    });

    testWidgets('lets whoever decides try again what was not passed on', (tester) async {
      final server = OutsideServer(
        permissions: 2,
        settings: has4k,
        film: newMedia(5, status4k: 3, requests: [newRequestAnswer(4, is4k: true)], serverId: 'm1'),
      );
      final ctx = await openMenu(tester, server);

      expect(find.text('Request in 4K'), findsNothing);
      await ctx.choose('Try the request again');

      expect(ctx.askedSeerr, contains('POST /request/7/retry'));
      await ctx.finish();
    });

    final cases = [
      ('the server has none', OutsideServer(permissions: mayAsk4k, film: newMedia(5))),
      ('they may not', OutsideServer(settings: has4k, film: newMedia(5))),
      ('it is there', OutsideServer(permissions: mayAsk4k, settings: has4k, film: newMedia(5, status4k: 5))),
      ('it is blocked', OutsideServer(permissions: mayAsk4k, settings: has4k, film: newMedia(6))),
      (
        'nothing is left',
        OutsideServer(
          permissions: mayAsk4k,
          settings: has4k,
          film: newMedia(5),
          quota: const {
            'movie': {'limit': 2, 'used': 2},
          },
        ),
      ),
    ];
    for (final (name, server) in cases) {
      testWidgets('has nothing about 4K when $name', (tester) async {
        final ctx = await openMenu(tester, server);

        expect(find.text('Request in 4K'), findsNothing);
        await ctx.finish();
      });
    }
  });
}
