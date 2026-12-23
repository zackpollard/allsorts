import 'dart:async';

import 'package:client/components/backdrop.dart';
import 'package:client/components/facts_line.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/quiet_panel.dart';
import 'package:client/components/server_picture.dart';
import 'package:client/components/spinner.dart';
import 'package:client/screens/details/details_heading.dart';
import 'package:client/screens/details/story.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/scope.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';

const _longStory =
    'Somebody goes somewhere and something happens to them, over and over, until it is no longer the same place. Then '
    'the others come as well, and nobody knows what to do about it any more, except for one, who has seen it all before '
    'and would rather not talk about that. In the end they all go home, some of them later than others, and it rains.';
const _crew = <String, Object?>{
  'Genres': ['Drama', 'Crime'],
  'People': [
    {'Id': 'd1', 'Name': 'Ada Moor', 'Type': 'Director'},
  ],
};
const _film = <String, Object?>{'Id': 'x', 'Name': 'Harbour', 'Type': 'Movie', 'ProductionYear': 2001};
const _series = <String, Object?>{'Id': 'x', 'Name': 'Harbour', 'Type': 'Series', 'ProductionYear': 2001};
const _season = <String, Object?>{
  'Id': 'x',
  'Name': 'Season 2',
  'Type': 'Season',
  'SeriesId': 'series',
  'SeriesName': 'Harbour',
};
const _collection = <String, Object?>{'Id': 'x', 'Name': 'Harbour', 'Type': 'BoxSet', 'ChildCount': 1};
const _person = <String, Object?>{'Id': 'x', 'Name': 'Ada Moor', 'Type': 'Person'};

/// Opens the page of what a card shows, and leaves the server the time it needs for everything that is not held.
Future<TestContext> _open(WidgetTester tester, Map<String, Object?> card, Map<String, Object?> answers) async {
  final ctx = TestContext(tester, answers);
  await ctx.start();
  openItem(tester.element(find.byType(HomeShell)), BaseItemDto(card));
  await ctx.settle();
  return ctx;
}

/// Where everything in the heading is that a card may know.
({double name, double facts, double? story}) _placesInHeading(WidgetTester tester, {required bool hasLogo}) {
  final story = find.byType(Story);
  final name = hasLogo
      ? find.descendant(of: find.byType(DetailsHeading), matching: find.byType(ServerPicture))
      : find.text('Harbour');
  return (
    name: tester.getTopLeft(name).dy,
    facts: tester.getTopLeft(find.byType(FactsLine)).dy,
    story: tester.any(story) ? tester.getTopLeft(story).dy : null,
  );
}

void main() {
  setUpAll(TestContext.loadRealText);

  group('the name stands where it does from the start', () {
    const tagline = {
      'Taglines': ['Nobody goes home.'],
    };
    const logo = {
      'ImageTags': {'Logo': 'l1'},
    };
    const episode = <String, Object?>{
      'Id': 'x',
      'Type': 'Episode',
      'Name': 'Chapter 1',
      'SeriesName': 'Harbour',
      'SeriesId': 'series',
      'IndexNumber': 1,
      'ParentIndexNumber': 1,
    };
    const story = {'Overview': _longStory};
    const shortStory = {'Overview': 'It rains.'};
    const cases = <(String, Map<String, Object?> card, Map<String, Object?> rest)>[
      ('for a film with a long story', _film, {..._crew, ...story}),
      ('for a film with a short story', _film, {..._crew, ...shortStory}),
      ('for a film nobody says anything about', _film, {}),
      ('with a tagline', {..._film, ...tagline}, {..._crew, ...story}),
      ('with a tagline and a short story', {..._film, ...tagline}, {..._crew, ...shortStory}),
      ('with a logo', {..._film, ...logo, ...tagline}, {..._crew, ...story}),
      ('for a film from home', {..._film, ...tagline, ...story}, _crew),
      ('for a film from home without genres', {..._film, ...story}, {}),
      ('for a series', {..._series, ...story}, {..._crew, 'ChildCount': 2}),
      ('for an episode', episode, {..._crew, ...story}),
      ('for an episode from home', {...episode, ...story}, {}),
      ('for a collection', _collection, {..._crew, ...story}),
    ];
    for (final (name, card, rest) in cases) {
      testWidgets(name, (tester) async {
        final answer = Completer<Object?>();
        final ctx = await _open(tester, card, {'GET /Items/x': answer});
        final hasLogo = card.containsKey('ImageTags');
        final before = _placesInHeading(tester, hasLogo: hasLogo);
        expect(before.story, card.containsKey('Overview') ? isNotNull : isNull);

        answer.complete({...card, ...rest});
        await ctx.settle();

        expect(find.byType(Spinner), findsNothing);
        final after = _placesInHeading(tester, hasLogo: hasLogo);
        expect((after.name, after.facts), (before.name, before.facts));
        expect(after.story, before.story ?? anything);
        await ctx.finish();
      });
    }

    for (final (name, series) in const <(String, Map<String, Object?>)>[
      ('with nothing more to say', {}),
      ('with a tagline', tagline),
      ('with a logo', logo),
      ('with a logo and a tagline', {...logo, ...tagline}),
    ]) {
      testWidgets('for a series $name, opened from the menu of an episode', (tester) async {
        final answer = Completer<Object?>();
        final hasLogo = series.containsKey('ImageTags');
        final known = {
          ...episode,
          'Id': 'e1',
          'SeriesId': 'x',
          'ParentBackdropItemId': 'x',
          'ParentBackdropImageTags': ['b1'],
          if (hasLogo) ...{'ParentLogoItemId': 'x', 'ParentLogoImageTag': 'l1'},
        };
        final ctx = TestContext(tester, {
          'GET /UserItems/Resume': newPage([known]),
          'GET /Items/e1': known,
          'GET /Items/x': answer,
        });
        await ctx.start();
        await ctx.hold(select);
        await ctx.choose('Go to the series');
        await ctx.settle();
        final before = _placesInHeading(tester, hasLogo: hasLogo);
        final backdrop = tester.widget<Backdrop>(find.byType(Backdrop)).artwork;
        expect(backdrop?.itemId, 'x');

        answer.complete({
          ..._series,
          ..._crew,
          ...story,
          ...series,
          'BackdropImageTags': ['b1'],
        });
        await ctx.settle();

        expect(find.byType(Story), findsOneWidget);
        final after = _placesInHeading(tester, hasLogo: hasLogo);
        expect((after.name, after.facts), (before.name, before.facts));
        expect(tester.widget<Backdrop>(find.byType(Backdrop)).artwork, backdrop);
        await ctx.finish();
      });
    }

    for (final (name, end) in const [('someone', null), ('someone who died', '2001-03-04T00:00:00Z')]) {
      testWidgets('for $name, whose work is asked for at once', (tester) async {
        final [person, work] = [Completer<Object?>(), Completer<Object?>()];
        final ctx = await _open(tester, _person, {'GET /Items/x': person, 'GET /Items': work});
        final top = tester.getTopLeft(find.text('Ada Moor')).dy;
        expect(ctx.server.to('/Items').where((request) => request.uri.query.contains('personIds=x')), isNotEmpty);

        person.complete({
          ..._person,
          'Overview': _longStory,
          'PremiereDate': '1950-03-05T00:00:00Z',
          'EndDate': ?end,
          'ProductionLocations': ['Bergen'],
        });
        await ctx.settle();

        expect(find.byType(Story), findsOneWidget);
        expect(tester.getTopLeft(find.text('Ada Moor')).dy, top);
        expect(ctx.isHighlighted('Favourite'), isTrue);
        work.complete(newPage([newFilm(1)]));
        await ctx.settle();
        expect(tester.getTopLeft(find.text('Ada Moor')).dy, top);
        expect(ctx.isHighlighted('Favourite'), isTrue);
        await ctx.finish();
      });
    }
  });

  testWidgets('shows what the card knows, and says nothing that may be wrong', (tester) async {
    final answer = Completer<Object?>();
    // In a row of what is new, the server counts the new episodes.
    final ctx = await _open(tester, {..._series, 'OfficialRating': '12', 'ChildCount': 6}, {'GET /Items/x': answer});
    expect(tester.widget<FactsLine>(find.byType(FactsLine)).facts.map((fact) => fact.text), ['2001', '12']);

    answer.complete({..._series, 'OfficialRating': '12', 'ChildCount': 2});
    await ctx.settle();

    expect(tester.widget<FactsLine>(find.byType(FactsLine)).facts.map((fact) => fact.text), [
      '2001',
      '12',
      '2 seasons',
    ]);
    await ctx.finish();
  });

  testWidgets('does not say when a film ends before it knows how far that was watched', (tester) async {
    final ctx = await _open(tester, newFilm(1), {'GET /Items/m1': Completer<Object?>()});
    expect(tester.widget<FactsLine>(find.byType(FactsLine)).facts.map((fact) => fact.text), ['2001', '1h 30m']);
    await ctx.finish();
  });

  testWidgets('of something that only has a name shows that, and offers no story', (tester) async {
    final ctx = await _open(
      tester,
      const {'Id': 'x', 'Name': 'Harbour', 'Type': 'Series'},
      {'GET /Items/x': Completer<Object?>()},
    );
    expect(find.text('Harbour'), findsOneWidget);
    expect(find.byType(Story), findsNothing);
    await ctx.shoot('card_bare');
    await ctx.finish();
  });

  testWidgets('keeps the picture behind it, also while the answer takes its place', (tester) async {
    const film = {
      ..._film,
      'BackdropImageTags': ['b1'],
    };
    final answer = Completer<Object?>();
    final ctx = TestContext(tester, {'GET /Items/x': answer})..servePictures();
    await ctx.start();
    openItem(tester.element(find.byType(HomeShell)), const BaseItemDto(film));
    await ctx.settle();
    await ctx.settlePictures();
    bool hasPicture() => tester
        .widgetList<RawImage>(find.descendant(of: find.byType(Backdrop), matching: find.byType(RawImage)))
        .any((picture) => picture.image != null);
    expect(hasPicture(), isTrue);

    answer.complete(film);

    while (tester.any(find.byType(LoadingPanel))) {
      await tester.pump();
      expect(hasPicture(), isTrue);
    }
    await ctx.settle();
    await ctx.finish();
  });

  testWidgets('something turns while the server takes long, and back leads away', (tester) async {
    for (final card in [_film, _season, _person, _collection]) {
      final ctx = await _open(tester, card, {
        'GET /Items/x': Completer<Object?>(),
        'GET /Shows/series/Episodes': Completer<Object?>(),
      });
      expect(find.byType(Spinner), findsOneWidget);
      expect(find.descendant(of: find.byType(Spinner), matching: find.byType(RotationTransition)), findsOneWidget);

      await ctx.back();

      expect(find.byType(Spinner), findsNothing);
      expect(find.byType(HomeShell), findsOneWidget);
      await ctx.finish();
    }
  });

  testWidgets('OK does nothing before the buttons are there, and the highlight is on the first of them then', (
    tester,
  ) async {
    final answer = Completer<Object?>();
    final ctx = await _open(tester, newFilm(1), {'GET /Items/m1': answer});
    final asked = ctx.server.requests.length;
    // Neither its song nor how to play it.
    expect(ctx.server.requests.where((request) => request.uri.path.contains('m1')), hasLength(1));
    await ctx.press([select, select, up, down, select]);
    expect(find.byType(DetailsScreen), findsOneWidget);
    expect(ctx.server.requests, hasLength(asked));

    answer.complete(newFilm(1));
    await ctx.settle();

    expect(ctx.isHighlighted('Play'), isTrue);
    await ctx.press([select]);
    expect(ctx.server.to('/Items/m1/PlaybackInfo'), isNotEmpty);
    await ctx.finish();
  });

  testWidgets('a first answer that fails gives its place to the message, and comes by itself later', (tester) async {
    final ctx = await _open(tester, newFilm(1), {'GET /Items/m1': const ServerUnreachable('gone')});
    expect(find.text("Can't reach your server"), findsOneWidget);
    expect(find.text('Film 1'), findsNothing);
    expect(ctx.isHighlighted('Try again'), isTrue);

    ctx.server.answers['GET /Items/m1'] = newFilm(1);
    await ctx.settle(retryDelay);

    expect(find.text('Film 1'), findsOneWidget);
    expect(ctx.isHighlighted('Play'), isTrue);
    await ctx.finish();
  });

  testWidgets('trying again shows the card once more', (tester) async {
    final ctx = await _open(tester, newFilm(1), {'GET /Items/m1': 500});
    final answer = Completer<Object?>();
    ctx.server.answers['GET /Items/m1'] = answer;

    await ctx.press([select]);

    expect(find.text('Film 1'), findsOneWidget);
    answer.complete(newFilm(1));
    await ctx.settle();
    expect(ctx.isHighlighted('Play'), isTrue);
    await ctx.finish();
  });

  testWidgets('a change in the library during the first answer keeps the newest one', (tester) async {
    final answers = [Completer<Object?>(), Completer<Object?>()];
    var asked = 0;
    final ctx = await _open(tester, newFilm(1), const {});
    await ctx.back();
    Future<void> answer(int number, String name) async {
      answers[number].complete({...newFilm(1), 'Name': name});
      await ctx.settle();
    }

    ctx.server.answers['GET /Items/m1'] = answers[asked++];
    openItem(tester.element(find.byType(HomeShell)), BaseItemDto(newFilm(1)));
    await ctx.settle();
    ctx.server.answers['GET /Items/m1'] = answers[asked++];
    SessionScope.of(tester.element(find.byType(DetailsScreen))).library.revision.value++;
    await ctx.settle();
    expect(find.byType(Spinner), findsOneWidget);

    await answer(1, 'The newest');
    expect(find.text('The newest'), findsOneWidget);
    expect(find.byType(Spinner), findsNothing);
    await answer(0, 'The oldest');

    expect(find.text('The newest'), findsOneWidget);
    expect(ctx.isHighlighted('Play'), isTrue);
    await ctx.finish();
  });

  testWidgets('of a season the name is there, and the remote starts at the episode to watch', (tester) async {
    final episodes = Completer<Object?>();
    final ctx = await _open(tester, _season, {'GET /Items/x': _season, 'GET /Shows/series/Episodes': episodes});
    expect(find.text('Season 2'), findsOneWidget);
    expect(find.text('Harbour'), findsOneWidget);
    expect(find.textContaining('episode'), findsNothing);
    final top = tester.getTopLeft(find.text('Season 2')).dy;
    await ctx.press([select, right, left]);

    episodes.complete(
      newPage([
        for (var number = 1; number <= 3; number++)
          {
            ...newFilm(number),
            'Type': 'Episode',
            'IndexNumber': number,
            'UserData': {'Played': number == 1},
          },
      ]),
    );
    await ctx.settle();

    expect(tester.getTopLeft(find.text('Season 2')).dy, top);
    expect(find.text('3 episodes'), findsOneWidget);
    await ctx.press([select]);
    expect(tester.widget<DetailsScreen>(find.byType(DetailsScreen)).itemId, 'm2');
    await ctx.finish();
  });

  testWidgets('of a season without episodes the remote starts on what there is to do', (tester) async {
    final episodes = Completer<Object?>();
    final ctx = await _open(tester, _season, {'GET /Items/x': _season, 'GET /Shows/series/Episodes': episodes});

    episodes.complete(newPage(const []));
    await ctx.settle();

    await ctx.press([select]);
    expect(ctx.server.changes, ['POST /UserPlayedItems/x']);
    await ctx.finish();
  });

  testWidgets('what someone is in can be there before they are', (tester) async {
    final answer = Completer<Object?>();
    final ctx = await _open(tester, _person, {
      'GET /Items/x': answer,
      'GET /Items': (ApiRequest request) =>
          newPage([if (request.uri.queryParameters['includeItemTypes'] == 'Movie') newFilm(1)]),
    });
    expect(find.byType(ItemCard), findsOneWidget);
    await ctx.press([down]);

    answer.complete(_person);
    await ctx.settle();

    expect(ctx.server.to('/Items').where((request) => request.uri.query.contains('includeItemTypes=Movie')).length, 1);
    // The remote stays where it is.
    await ctx.press([select]);
    expect(tester.widget<DetailsScreen>(find.byType(DetailsScreen)).itemId, 'm1');
    await ctx.finish();
  });

  testWidgets('without what someone is in, the message waits for them', (tester) async {
    final answer = Completer<Object?>();
    final ctx = await _open(tester, _person, {'GET /Items/x': answer, 'GET /Items': 500});
    expect(find.text('Something went wrong'), findsNothing);

    answer.complete(_person);
    await ctx.settle();

    expect(find.text('Something went wrong'), findsOneWidget);
    expect(find.text('Ada Moor'), findsOneWidget);
    await ctx.finish();
  });
}
