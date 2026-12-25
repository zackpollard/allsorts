import 'dart:async';
import 'dart:math';

import 'package:client/components/button_tiles.dart';
import 'package:client/components/sheet.dart';
import 'package:client/icons.dart';
import 'package:client/screens/details/details_heading.dart';
import 'package:client/screens/details/page_choice.dart';
import 'package:client/screens/details/story.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/theme.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

Map<String, Object?> _seen(Duration position) => {
  'UserData': {'PlaybackPositionTicks': position.inTicks},
};

String _sentences(int count) => [for (var i = 1; i <= count; i++) 'This is sentence $i of a story.'].join(' ');

final _half = newFilm(1, extra: {..._seen(const Duration(minutes: 30)), 'Overview': _sentences(20)});

/// One of every kind that this page is for, each with all it can have.
final _kinds = <String, Map<String, Object?>>{
  'a film': {
    ..._half,
    'Name': 'The Extraordinarily Long and Winding Tale of the Clockmaker Who Mislaid the Whole of October',
    'Taglines': ['Time is what you lose when you are not looking for it, and he was not looking.'],
    'Genres': ['Drama', 'Adventure', 'Comedy'],
    'OfficialRating': '12A',
    'CommunityRating': 8.4,
    'CriticRating': 94,
    'People': [
      for (var i = 1; i <= 5; i++) {'Id': 'p$i', 'Name': 'Person Number $i', 'Type': 'Actor', 'Role': 'The keeper $i'},
      {'Id': 'p6', 'Name': 'Greta Holloway', 'Type': 'Director'},
    ],
    'GenreItems': [
      for (final genre in ['Drama', 'Adventure', 'Comedy']) {'Id': genre, 'Name': genre},
    ],
  },
  'a video': {'Id': 'bare', 'Name': 'Untitled Tape', 'Type': 'Video'},
  'an episode': {
    ...newFilm(2, extra: _seen(const Duration(minutes: 80))),
    'Name': 'The one where nobody can find the lamp',
    'Type': 'Episode',
    'SeriesId': 'series',
    'SeriesName': 'Harbour Lights',
    'SeasonId': 'season1',
    'ParentIndexNumber': 1,
    'IndexNumber': 2,
    'PremiereDate': '2021-03-07T00:00:00Z',
    'Overview': _sentences(1),
  },
  'an episode that is not there': {
    'Id': 'missing',
    'Name': 'Lost',
    'Type': 'Episode',
    'LocationType': 'Virtual',
    'SeriesId': 'series',
    'SeriesName': 'Harbour Lights',
    'SeasonId': 'season1',
    'ParentIndexNumber': 1,
    'IndexNumber': 3,
    'PremiereDate': '2021-03-14T00:00:00Z',
  },
  'a series': {
    'Id': 'series',
    'Name': 'Harbour Lights',
    'Type': 'Series',
    'ProductionYear': 2020,
    'ChildCount': 1,
    'Overview': _sentences(40),
  },
  'a season': {'Id': 'season1', 'Name': 'Season 1', 'Type': 'Season', 'SeriesId': 'series', 'SeriesName': 'Harbour'},
  'a music video': {
    ...newFilm(3),
    'Type': 'MusicVideo',
    'Artists': ['The Low Tide Orchestra'],
  },
  'a book': {'Id': 'book', 'Name': 'Lamps', 'Type': 'Book', 'Overview': _sentences(3)},
  'a collection': {'Id': 'box', 'Name': 'Rain', 'Type': 'BoxSet', 'Overview': _sentences(3)},
  'a playlist': {'Id': 'list', 'Name': 'Sunday', 'Type': 'Playlist'},
  'a person': {
    'Id': 'person',
    'Name': 'Ada Moorcroft-Lindgren',
    'Type': 'Person',
    'Overview': _sentences(20),
    'PremiereDate': '1950-03-05T00:00:00Z',
    'ProductionLocations': ['Bergen, Norway'],
  },
};

Map<String, Object?> _newEpisode(int number) => {
  ...newFilm(100 + number),
  'Id': 'e$number',
  'Name': 'Chapter $number of a series with long names',
  'Type': 'Episode',
  'SeriesId': 'series',
  'SeriesName': 'Harbour Lights',
  'SeasonId': 'season1',
  'ParentIndexNumber': 1,
  'IndexNumber': number,
  'Overview': _sentences(4),
};

final _answers = <String, Object?>{
  for (final item in _kinds.values) 'GET /Items/${item['Id']}': item,
  'GET /Shows/NextUp': newPage([_newEpisode(2)]),
  'GET /Shows/series/Seasons': newPage([_kinds['a season']!]),
  'GET /Shows/series/Episodes': newPage([for (var i = 1; i <= 6; i++) _newEpisode(i)]),
  'GET /Items/m1/Similar': newPage([for (var i = 4; i <= 9; i++) newFilm(i)]),
  'GET /Playlists/list/Items': newPage([for (var i = 1; i <= 9; i++) newFilm(i)]),
  'GET /Items': (ApiRequest request) =>
      newPage(request.uri.queryParameters['parentId'] == 'box' ? [for (var i = 1; i <= 9; i++) newFilm(i)] : const []),
};

Future<TestContext> _open(
  WidgetTester tester,
  Map<String, Object?> card, {
  Map<String, Object?> answers = const {},
  Size size = _phone,
  double textScale = 1,
}) async {
  final ctx = TestContext(tester, {..._answers, 'GET /Items/${card['Id']}': card, ...answers});
  await ctx.start(phone: size, edges: _edges, textScale: textScale);
  ctx.services.hands!.useFinger();
  openItem(tester.element(find.byType(HomeShell, skipOffstage: false)), BaseItemDto(card));
  await ctx.settle();
  return ctx;
}

Future<void> _tap(TestContext ctx, Finder what) async {
  await ctx.fingers.tap(ctx.tester.getCenter(what));
  await ctx.settle();
}

/// Through the page to its end, a screen at a time.
Future<void> _goToEnd(TestContext ctx) async {
  final position = _positionOf(ctx.tester);
  while (position.extentAfter > 0) {
    position.jumpTo(min(position.pixels + position.viewportDimension, position.maxScrollExtent));
    await ctx.settle(const Duration(milliseconds: 100));
  }
}

/// Of the page itself, and not of a row in it.
ScrollPosition _positionOf(WidgetTester tester) => tester
    .stateList<ScrollableState>(find.byType(Scrollable))
    .map((state) => state.position)
    .lastWhere((position) => position.axis == Axis.vertical);

void main() {
  group('a film on a phone', () {
    testWidgets('has its main button over the whole line, which says how much is left', (tester) async {
      final ctx = await _open(tester, _half);
      final button = find.byType(BroadButton);
      final place = tester.getRect(button);

      expect(place.left, 16);
      expect(place.right, _phone.width - 16);
      expect(find.descendant(of: button, matching: find.textContaining(RegExp(r'1h\s0m\sleft'))), findsOneWidget);
      expect(place.top, greaterThan(tester.getRect(find.byType(Story)).bottom));
      for (final label in ['From the start', 'Watched', 'Favourite', 'More']) {
        expect(tester.getRect(find.widgetWithText(ButtonTile, label)).top, greaterThan(place.bottom), reason: label);
      }
      expectTargets(tester);
      await _tap(ctx, button);

      expect(find.byType(PlayerScreen), findsOneWidget);
      final started = ctx.server.to('/Sessions/Playing').single.body! as Map<String, Object?>;
      expect(started['PositionTicks'], const Duration(minutes: 30).inTicks);
      await ctx.finish();
    });

    testWidgets('opens the rest of a long story, and of a short one the same', (tester) async {
      final ctx = await _open(tester, _half);
      final story = tester.getSize(find.byType(Story));
      expect(story.height, moreOrLessEquals(Story.heightFor(tester.element(find.byType(Story)), 3), epsilon: 2));

      await _tap(ctx, find.byType(Story));

      expect(find.textContaining('sentence 20 of a story'), findsOneWidget);
      expect(find.byType(DetailsScreen), findsNothing);
      await ctx.finish();
    });

    testWidgets('has its choices in lines, each with what is in force, and a sheet to change that', (tester) async {
      final ctx = await _open(tester, _half);
      final audio = find.widgetWithText(ChoiceLine, 'Audio');
      expect(find.descendant(of: audio, matching: find.text('English')), findsOneWidget);
      expect(tester.getSize(audio).height, greaterThanOrEqualTo(48));

      await _tap(ctx, audio);
      expect(find.byType(SheetPage), findsOneWidget);
      await _tap(ctx, find.text('French'));

      expect(find.descendant(of: audio, matching: find.text('French')), findsOneWidget);
      await _tap(ctx, find.byType(BroadButton));
      final plan = ctx.server.to('/Items/m1/PlaybackInfo').last.body! as Map<String, Object?>;
      expect(plan['AudioStreamIndex'], 2);
      await ctx.finish();
    });

    testWidgets('keeps its name in its place when the rest of it comes', (tester) async {
      final slow = Completer<Object?>();
      final ctx = await _open(tester, newFilm(1), answers: {'GET /Items/m1': slow});
      final before = tester.getRect(find.text('Film 1'));

      slow.complete({
        ..._half,
        'Genres': ['Drama'],
      });
      await ctx.settle();

      expect(tester.getRect(find.text('Film 1')), before);
      expect(find.text('Drama'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('ends right below its last section', (tester) async {
      final ctx = await _open(tester, _half);

      await _goToEnd(ctx);

      final last = tester.getRect(find.text('Film 4').last);
      expect(_positionOf(tester).extentAfter, 0);
      expect(_phone.height - last.bottom, lessThan(_edges.bottom + 80));
      await ctx.finish();
    });

    testWidgets('goes home from its menu, below everything else', (tester) async {
      final ctx = await _open(tester, _half);

      await _tap(ctx, find.text('More'));
      expect(ctx.choices.last, 'Home');
      await _tap(ctx, find.text('Home').last);

      expect(find.byType(DetailsScreen), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('a season says how it goes on, and can be marked as watched', (tester) async {
    final ctx = await _open(
      tester,
      _kinds['a season']!,
      answers: {
        'GET /Shows/series/Episodes': newPage([
          {
            ..._newEpisode(1),
            'UserData': {'Played': true},
          },
          {..._newEpisode(2), ..._seen(const Duration(minutes: 30))},
        ]),
        'POST /UserPlayedItems/season1': const {'Played': true},
      },
    );
    final button = find.byType(BroadButton);
    expect(
      find.descendant(of: button, matching: find.textContaining(RegExp(r'Resume\sS1\sE2.+1h\s0m\sleft'))),
      findsOneWidget,
    );

    await _tap(ctx, find.widgetWithText(ButtonTile, 'Watched'));

    expect(ctx.server.to('/UserPlayedItems/season1'), hasLength(1));
    await ctx.finish();
  });

  testWidgets('has its buttons beside each other in a low window, with the main one in white', (tester) async {
    const size = Size(844, 390);
    final ctx = await _open(tester, _half, size: size);

    final button = find.textContaining('Resume');
    expect(tester.getRect(button).bottom, lessThan(size.height));
    expect(tester.widget<Text>(button).style!.color, Palette.onFocus);
    expect(find.byType(ButtonTile), findsNothing);
    expectTargets(tester);
    await ctx.finish();
  });

  // Whatever does not fit is reported as an error by itself.
  group('every kind of title fits', () {
    for (final (form, size, textScale) in [
      ('a phone', _phone, 1.0),
      ('a small phone', const Size(360, 640), 2.0),
      ('a phone that lies', const Size(844, 390), 1.0),
      ('a phone that lies', const Size(844, 390), 2.0),
      ('a tablet', const Size(820, 1180), 2.0),
      ('a tablet that lies', const Size(1180, 820), 1.0),
    ]) {
      testWidgets('$form, with texts at $textScale', (tester) async {
        final ctx = await _open(tester, _kinds['a video']!, size: size, textScale: textScale);
        for (final MapEntry(key: kind, value: card) in _kinds.entries) {
          openItem(tester.element(find.byType(HomeShell, skipOffstage: false)), BaseItemDto(card));
          await ctx.settle();
          expect(find.textContaining('${card['Name']}'.split(' ').first), findsWidgets, reason: kind);

          await _goToEnd(ctx);
          await ctx.back();
        }
        await ctx.finish();
      });
    }
  });

  for (final (kind, headings) in [
    ('a film', ['The Extraordinarily Long', 'Cast and crew', 'More like this']),
    ('a series', ['Harbour Lights']),
    ('a season', ['Season 1']),
    ('a playlist', ['Sunday']),
    ('a person', ['Ada Moorcroft-Lindgren']),
  ]) {
    testWidgets('leads a screen reader from heading to heading on the page of $kind', (tester) async {
      final semantics = tester.ensureSemantics();
      final ctx = await _open(tester, _kinds[kind]!, size: const Size(390, 2400));

      for (final heading in headings) {
        expect(tester.getSemantics(find.textContaining(heading).last), isSemantics(isHeader: true), reason: heading);
      }
      semantics.dispose();
      await ctx.finish();
    });
  }

  testWidgets('says first what it is about, and then its story, which opens', (tester) async {
    final semantics = tester.ensureSemantics();
    final ctx = await _open(tester, {..._half, 'Overview': 'Once upon a time.'});

    final heading = tester.getSemantics(find.text('Film 1').last);
    final story = tester.getSemantics(find.text('Once upon a time.'));
    expect(heading.label, allOf(startsWith('Film 1'), contains('2001'), isNot(contains('Once'))));
    expect(heading, isNot(isSemantics(hasTapAction: true)));
    expect(story, isSemantics(label: 'Once upon a time.', isButton: true, hasTapAction: true));
    semantics.dispose();
    await ctx.finish();
  });

  testWidgets('leaves out when it ends, and takes no fact apart, on a page that is narrow', (tester) async {
    final ctx = await _open(tester, _kinds['a film']!);

    final heading = find.byType(DetailsHeading);
    expect(find.descendant(of: heading, matching: find.textContaining('94%\u00a0of\u00a0critics')), findsOneWidget);
    expect(find.textContaining('Ends'), findsNothing);
    await ctx.finish();
  });

  testWidgets('leaves the star beside its number with every size of texts', (tester) async {
    for (final textScale in [1.0, 1.3, 1.6, 2.0]) {
      final ctx = await _open(tester, _kinds['a film']!, textScale: textScale);

      final (star, rating) = (find.byIcon(AppIcons.star).first, find.textContaining('8.4').last);
      expect(tester.getSize(rating).height, lessThan(2 * tester.getSize(star).height), reason: '$textScale');
      await ctx.finish();
    }
  });

  testWidgets('turns with the phone, and stays where it was', (tester) async {
    final ctx = await _open(tester, _kinds['a series']!);
    await ctx.fingers.throwAcross(const Offset(20, 700), const Offset(20, 500));
    await ctx.settle();
    final requests = ctx.server.to('/Shows/series/Seasons').length;

    ctx.platform.takeInHand(const Size(844, 390));
    tester.view.physicalSize = const Size(844, 390);
    await ctx.settle();
    tester.view.physicalSize = _phone;
    await ctx.settle();

    expect(_positionOf(tester).pixels, greaterThan(0));
    expect(ctx.server.to('/Shows/series/Seasons'), hasLength(requests));
    await ctx.finish();
  });

  testWidgets('is all within reach of the keys in a narrow window', (tester) async {
    final ctx = TestContext(tester, {..._answers, 'GET /Items/m1': _half});
    await ctx.start(window: const Size(480, 700));
    openItem(tester.element(find.byType(HomeShell)), BaseItemDto(_half));
    await ctx.settle();
    expect(ctx.isHighlighted('More'), isFalse);

    await ctx.press([up]);
    expect(tester.widget<Story>(find.byType(Story)).focusNode.hasFocus, isTrue);
    await ctx.press([down, down, down, select]);

    expect(ctx.choices, ['English', 'French']);
    await ctx.back();
    await ctx.press([down]);
    expect(find.text('More like this').hitTestable(), findsOneWidget);
    await ctx.finish();
  });
}
