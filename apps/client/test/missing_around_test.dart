import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/components/section_column.dart';
import 'package:client/components/shelf_row.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'outside_server.dart';
import 'seerr_server.dart';

Map<String, Object?> _newNumbered(Map<String, Object?> item, int number) => {
  ...item,
  'ProviderIds': {'Tmdb': '$number'},
};

Map<String, Object?> _newCard(int number, String title, {int? status}) => {
  'id': number,
  'mediaType': 'movie',
  'title': title,
  'releaseDate': '2012-05-01',
  if (status != null) 'mediaInfo': {'mediaType': 'movie', ...newMedia(status)},
};

final _film = _newNumbered(newFilm(1), 11);
const _person = <String, Object?>{
  'Id': 'p1',
  'Name': 'Ida Berg',
  'Type': 'Person',
  'ProviderIds': {'Tmdb': '21'},
};
final _series = _newNumbered(const {'Id': 'series', 'Name': 'Harbour Lights', 'Type': 'Series'}, 12);
final _collection = _newNumbered(const {'Id': 'box', 'Name': 'The Tides', 'Type': 'BoxSet'}, 30);

/// The film 11 is the first of a collection of four, of which one more is here and one is blocked.
final _answers = <String, Object?>{
  'GET /Items/m1': _film,
  'GET /Items/series': _series,
  'GET /Items/p1': _person,
  'GET /Items/box': _collection,
  'GET /api/v1/movie/11': {
    'id': 11,
    'title': 'Low Tide',
    'mediaInfo': newMedia(5),
    'collection': {'id': 30},
  },
  'GET /api/v1/collection/30': {
    'id': 30,
    'parts': [
      _newCard(11, 'Low Tide', status: 5),
      _newCard(31, 'Spring Tide'),
      _newCard(32, 'Neap Tide', status: 5),
      _newCard(33, 'Red Tide', status: 6),
    ],
  },
};

const _title = 'Not in your library';

String? _focused(WidgetTester tester) =>
    tester.widgetList<ItemCard>(find.byType(ItemCard)).where((card) => card.isFocused).firstOrNull?.item.name;

/// What the last row of the page shows.
List<String?> _missing(WidgetTester tester) {
  expect(tester.widget<SectionColumn>(find.byType(SectionColumn).last).sections.last.id, 'missing');
  return [for (final item in tester.widget<ShelfRow>(find.widgetWithText(ShelfRow, _title)).items!) item.name];
}

Future<TestContext> _open(
  WidgetTester tester,
  Map<String, Object?> item, {
  OutsideServer? server,
  Map<String, Object?> answers = const {},
}) => openOutside(tester, server ?? OutsideServer(), item: BaseItemDto(item), answers: {..._answers, ...answers});

/// Down to the last row, which is asked for on the way.
Future<void> _goDown(TestContext ctx) async {
  await ctx.press([down, down]);
  await ctx.press([for (var i = 0; i < 8; i++) down]);
}

void main() {
  group('ends with what is not in the library:', () {
    testWidgets('of a film the rest of its collection, and then what is like it', (tester) async {
      final ctx = await _open(tester, _film);

      await _goDown(ctx);

      expect(_missing(tester), ['Spring Tide', 'High Water']);
      expect(_focused(tester), 'Spring Tide');
      await ctx.finish();
    });

    testWidgets('of a series what is like it', (tester) async {
      final ctx = await _open(
        tester,
        _series,
        answers: {
          'GET /Shows/series/Seasons': newPage(const []),
          'GET /api/v1/tv/12/recommendations': {
            'results': [
              {'id': 14, 'mediaType': 'tv', 'name': 'The Lighthouse'},
            ],
          },
        },
      );

      await _goDown(ctx);

      expect(_missing(tester), ['The Lighthouse']);
      await ctx.finish();
    });

    testWidgets('of a person what else they are in', (tester) async {
      final ctx = await _open(tester, _person);

      await _goDown(ctx);

      expect(_missing(tester), ['High Water']);
      await ctx.finish();
    });

    testWidgets('of a collection the films it lacks, below its grid', (tester) async {
      final server = OutsideServer()..library = [for (var i = 1; i <= 9; i++) newFilm(i)];
      final ctx = await _open(tester, _collection, server: server);
      await ctx.press([down]);
      expect(_focused(tester), 'Film 1');

      // Whoever holds the key wants to get to the end of the grid.
      await ctx.hold(down);
      expect(_focused(tester), 'Film 8');
      await ctx.press([down]);

      expect(_missing(tester), ['Spring Tide']);
      expect(_focused(tester), 'Spring Tide');
      await ctx.press([up]);
      expect(_focused(tester), 'Film 8');
      await ctx.finish();
    });
  });

  testWidgets('has nothing that is in the grid above, also when the service does not know that', (tester) async {
    final parts = [_newCard(11, 'Low Tide'), _newCard(31, 'Spring Tide'), _newCard(32, 'Neap Tide')];
    final server = OutsideServer()
      ..library = [
        for (final (index, part) in [parts.first, parts.last].indexed)
          _newNumbered({...newFilm(index), 'Name': part['title']}, part['id']! as int),
      ];
    final ctx = await _open(
      tester,
      _collection,
      server: server,
      answers: {
        'GET /api/v1/collection/30': {'id': 30, 'parts': parts},
      },
    );

    await _goDown(ctx);

    expect(_missing(tester), ['Spring Tide']);
    await ctx.finish();
  });

  testWidgets('is asked for when everything else is there', (tester) async {
    final similar = Completer<Object?>();
    final ctx = await _open(tester, _film, answers: {'GET /Items/m1/Similar': similar});
    expect(ctx.askedSeerr, isNot(contains('GET /movie/11')));

    similar.complete(newPage(const []));
    await ctx.settle();
    await _goDown(ctx);

    expect(_focused(tester), 'Spring Tide');
    await ctx.finish();
  });

  testWidgets('is asked for only when someone goes down the page', (tester) async {
    final ctx = await _open(tester, _film);
    await tester.pump(const Duration(minutes: 1));
    expect(ctx.askedSeerr, isNot(contains('GET /movie/11')));

    // The buttons for sound and subtitles are not a row yet.
    await ctx.press([down, right]);
    expect(ctx.askedSeerr, isNot(contains('GET /movie/11')));

    await ctx.press([down]);

    expect(ctx.askedSeerr.where((question) => question == 'GET /movie/11'), hasLength(1));
    await ctx.press([up, down]);
    expect(ctx.askedSeerr.where((question) => question == 'GET /movie/11'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('comes at once where there is nothing else to go down to', (tester) async {
    final ctx = await _open(tester, _person);

    expect(_missing(tester), ['High Water']);
    await ctx.finish();
  });

  testWidgets('leaves the page as it is without an answer', (tester) async {
    final ctx = await _open(tester, _film, answers: {'GET /api/v1/movie/11': const ServerUnreachable('')});

    await _goDown(ctx);

    expect(find.text(_title), findsNothing);
    expect(_focused(tester), 'Film 50');
    await ctx.finish();
  });

  testWidgets('goes when they are signed out there, and leaves the highlight above', (tester) async {
    final ctx = await _open(tester, _film);
    await _goDown(ctx);
    expect(find.text(_title), findsOneWidget);

    await ctx.session.seerr.disconnect();
    await ctx.settle();

    expect(find.text(_title), findsNothing);
    expect(_focused(tester), 'Film 50');
    await ctx.finish();
  });

  testWidgets('shows on its card what was asked for from there', (tester) async {
    final server = OutsideServer();
    final ctx = await _open(
      tester,
      _person,
      server: server,
      answers: {
        'GET /api/v1/person/21/combined_credits': {
          'cast': [_newCard(11, 'Low Tide')],
        },
        'GET /api/v1/movie/11': server.answers['GET /api/v1/movie/11'],
      },
    );
    await _goDown(ctx);

    await ctx.hold(select);
    await ctx.choose('Request');

    expect(server.sent, hasLength(1));
    expect(find.text('Requested · 2012'), findsOneWidget);
    expect(_focused(tester), 'Low Tide');
    await ctx.finish();
  });
}
