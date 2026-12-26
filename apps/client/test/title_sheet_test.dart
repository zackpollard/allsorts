import 'dart:async';

import 'package:client/components/button_tiles.dart';
import 'package:client/components/edges.dart';
import 'package:client/components/option_menu.dart';
import 'package:client/components/sheet.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/item_menu.dart';
import 'package:client/screens/open_item.dart';
import 'package:client/screens/player_screen.dart';
import 'package:client/screens/title_sheet.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

final _half = {
  'UserData': {'PlaybackPositionTicks': const Duration(minutes: 66).inTicks},
};

/// Somebody for whom nothing plays.
const _reader = <String, Object?>{
  'GET /Users/Me': {
    'Id': 'u1',
    'Policy': {'EnableMediaPlayback': false},
  },
};

const _series = <String, Object?>{'Id': 'series', 'Name': 'Harbour', 'Type': 'Series'};

/// Holds the picture of [item] on the page of a film like it.
Future<TestContext> _open(
  WidgetTester tester,
  Map<String, Object?> item, {
  Map<String, Object?> answers = const {},
  double textScale = 1,
  EdgeInsets edges = _edges,
  void Function(TestContext ctx)? prepare,
}) async {
  final ctx = TestContext(tester, {
    'GET /Items/m9': newFilm(9),
    'GET /Items/m9/Similar': newPage([item]),
    'GET /Items/${item['Id']}': item,
    ...answers,
  });
  prepare?.call(ctx);
  await ctx.start(phone: _phone, edges: edges, textScale: textScale);
  ctx.services.hands!.useFinger();
  openItem(tester.element(find.byType(HomeShell)), BaseItemDto(newFilm(9)));
  await ctx.settle();
  await ctx.fingers.pull(const Offset(20, 700), const Offset(20, 200));
  await ctx.settle();
  await ctx.fingers.hold(tester.getCenter(find.text('${item['Name']}').last));
  await ctx.settle();
  return ctx;
}

Future<void> _tap(TestContext ctx, Finder what) async {
  await ctx.fingers.tap(ctx.tester.getCenter(what));
  await ctx.settle();
}

List<String> _tiles(WidgetTester tester) => [
  for (final tile in tester.widgetList<ButtonTile>(
    find.descendant(of: find.byType(TitleSheet), matching: find.byType(ButtonTile)),
  ))
    tile.label,
];

List<String> _rows(WidgetTester tester) => [
  for (final row in tester.widgetList<OptionRow>(find.byType(OptionRow))) row.option.label,
];

Finder _inSheet(Finder what) => find.descendant(of: find.byType(TitleSheet), matching: what);

void main() {
  testWidgets('says what it is about, and has what people do most in reach and the rest below that', (tester) async {
    final ctx = await _open(tester, newFilm(1, extra: _half));

    final name = tester.getRect(_inSheet(find.text('Film 1')));
    final foot = tester.getRect(_inSheet(find.byType(BroadButton)));
    expect(_inSheet(find.text('2001   1h 30m   24 min left')), findsOneWidget);
    expect(_tiles(tester), ['From the start', 'Watched', 'Favourite']);
    expect(_rows(tester), [
      'Details',
      'Play on another device',
      'Remove from Continue watching',
      'Add to a playlist',
      'About the file',
      'Home',
    ]);
    expect(name.bottom, lessThan(tester.getRect(_inSheet(find.byType(ButtonTile)).first).top));
    expect(foot.bottom, lessThanOrEqualTo(_phone.height - _edges.bottom));
    expect((foot.left, foot.right), (16, _phone.width - 16));
    expectTargets(tester);
    await ctx.finish();
  });

  testWidgets('plays from its foot', (tester) async {
    final ctx = await _open(tester, newFilm(1, extra: _half));

    await _tap(ctx, _inSheet(find.widgetWithText(BroadButton, 'Resume')));

    expect(find.byType(SheetPage), findsNothing);
    expect(find.byType(PlayerScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('marks a title and goes away, and the next time it is marked', (tester) async {
    final film = newFilm(1);
    final ctx = await _open(
      tester,
      film,
      answers: {
        'POST /UserPlayedItems/m1': const {'Played': true},
      },
    );
    expect(tester.widget<ButtonTile>(_inSheet(find.widgetWithText(ButtonTile, 'Watched'))).isOn, isFalse);

    await _tap(ctx, _inSheet(find.text('Watched')));
    expect(find.byType(SheetPage), findsNothing);
    expect(ctx.server.to('/UserPlayedItems/m1').single.method, 'POST');
    ctx.server.answers['GET /Items/m1'] = {
      ...film,
      'UserData': {'Played': true},
    };
    await ctx.fingers.hold(tester.getCenter(find.text('Film 1').last));
    await ctx.settle();

    expect(tester.widget<ButtonTile>(_inSheet(find.widgetWithText(ButtonTile, 'Watched'))).isOn, isTrue);
    await ctx.finish();
  });

  testWidgets('is there before the server has said all, and grows with that', (tester) async {
    final full = Completer<Object?>();
    final ctx = await _open(tester, newFilm(1), answers: {'GET /Items/m1': full});
    expect(_rows(tester), isNot(contains('Delete')));

    full.complete(newFilm(1, extra: const {'CanDelete': true}));
    await ctx.settle();

    expect(_rows(tester), contains('Delete'));
    expect(_rows(tester).last, 'Home');
    await ctx.finish();
  });

  testWidgets('goes on with what the card knows when the server does not answer', (tester) async {
    final ctx = await _open(tester, newFilm(1), answers: {'GET /Items/m1': const ServerUnreachable('')});

    expect(_rows(tester), contains('Details'));
    await _tap(ctx, _inSheet(find.text('Details')));
    expect(tester.widget<DetailsScreen>(find.byType(DetailsScreen).last).itemId, 'm1');
    await ctx.finish();
  });

  testWidgets('has no foot for what cannot be played', (tester) async {
    final ctx = await _open(tester, newFilm(1), answers: _reader);

    expect(_inSheet(find.byType(BroadButton)), findsNothing);
    expect(_tiles(tester), ['Watched', 'Favourite']);
    expect(tester.getRect(_inSheet(find.text('Home'))).bottom, lessThan(_phone.height - _edges.bottom));
    await ctx.finish();
  });

  testWidgets('goes out behind the buttons of the system, and ends above them', (tester) async {
    for (final (edges, isOut) in [(_edges, false), (const EdgeInsets.only(top: 24, bottom: 48), true)]) {
      final ctx = await _open(tester, newFilm(1), answers: _reader, edges: edges, textScale: 2);

      final fade = _inSheet(find.byType(EdgeFade));
      expect(fade, isOut ? findsOneWidget : findsNothing);
      await ctx.fingers.pull(const Offset(200, 700), const Offset(200, 100));
      await ctx.settle();
      if (isOut) {
        final last = tester.getRect(find.descendant(of: find.byType(OptionRow).last, matching: find.byType(Text)).last);
        expect(last.bottom, lessThan(tester.getRect(fade).top));
      }
      await ctx.finish();
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('leads home from there, but not where that already is', (tester) async {
    final ctx = await _open(tester, newFilm(1));

    await _tap(ctx, _inSheet(find.text('Home')));
    expect(find.byType(DetailsScreen), findsNothing);
    await ctx.fingers.hold(tester.getCenter(find.text('Film 2').hitTestable().first));
    await ctx.settle();

    expect(find.byType(TitleSheet), findsOneWidget);
    expect(_rows(tester), isNot(contains('Home')));
    await ctx.finish();
  });

  group('to take along', () {
    void prepare(TestContext ctx) => ctx.platform.titles = FakeTitles();

    testWidgets('has a tile in the sheet and on the page', (tester) async {
      final ctx = await _open(tester, _series, prepare: prepare);
      expect(_tiles(tester), ['Shuffle', 'Watched', 'Favourite', 'Download']);

      await _tap(ctx, _inSheet(find.text('Download')));
      expect(find.text('Always the next 3 episodes'), findsOneWidget);
      await ctx.back();
      openItem(tester.element(find.byType(HomeShell, skipOffstage: false)), const BaseItemDto(_series));
      await ctx.settle();
      await _tap(ctx, find.text('Download').hitTestable());

      expect(find.text('Always the next 3 episodes'), findsOneWidget);
      await ctx.finish();
    });

    testWidgets('is not offered for what cannot be', (tester) async {
      final ctx = await _open(tester, const {'Id': 'box', 'Name': 'Rain', 'Type': 'BoxSet'}, prepare: prepare);

      expect(_tiles(tester), isNotEmpty);
      expect(_inSheet(find.text('Download')), findsNothing);
      await ctx.finish();
    });

    testWidgets('is not offered where nothing can', (tester) async {
      final ctx = await _open(tester, _series);

      expect(find.text('Download'), findsNothing);
      await ctx.finish();
    });
  });

  testWidgets('has a line for each of two artists with the same name', (tester) async {
    const song = {
      'Id': 'song',
      'Name': 'Slack Water',
      'Type': 'Audio',
      'ArtistItems': [
        {'Id': 'a1', 'Name': 'Low Tide'},
        {'Id': 'a2', 'Name': 'Low Tide'},
      ],
    };
    final ctx = TestContext(tester, {'GET /Items/song': song});
    await ctx.start(phone: _phone, edges: _edges);
    unawaited(showItemMenu(tester.element(find.byType(HomeShell)), const BaseItemDto(song)));
    await ctx.settle();

    expect(_rows(tester).where((label) => label.contains('Low Tide')), hasLength(2));
    await ctx.finish();
  });

  testWidgets('scrolls with very large texts, with its foot in sight', (tester) async {
    final ctx = await _open(tester, newFilm(1, extra: _half), textScale: 2);
    expect(_inSheet(find.text('Resume')).hitTestable(), findsOneWidget);

    for (var i = 0; i < 6; i++) {
      await ctx.fingers.throwAcross(const Offset(200, 600), const Offset(200, 300));
      await ctx.settle();
    }

    expect(_inSheet(find.text('Home')).hitTestable(), findsOneWidget);
    expectTargets(tester);
    await ctx.finish();
  });

  testWidgets('is all within reach of the keys in a narrow window', (tester) async {
    final ctx = TestContext(tester, {
      'GET /Items/Latest': [newFilm(1, extra: _half)],
      'GET /Items/m1': newFilm(1, extra: _half),
    });
    await ctx.start(window: const Size(480, 700));
    await ctx.press([down, down]);
    await ctx.hold(enterKey);
    bool isOn(String label) => tester.widget<BroadButton>(_inSheet(find.widgetWithText(BroadButton, label))).isFocused;
    expect(isOn('Resume'), isTrue);

    await ctx.press([up, right]);
    expect(isOn('Resume'), isFalse);
    expect(tester.widget<ButtonTile>(_inSheet(find.widgetWithText(ButtonTile, 'Watched'))).isFocused, isTrue);
    await ctx.press([for (var i = 0; i < _rows(tester).length; i++) down]);
    expect(tester.widgetList<OptionRow>(find.byType(OptionRow)).last.isFocused, isTrue);
    await ctx.press([down, select]);

    expect(find.byType(PlayerScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('stays as it is when what asked for it goes away', (tester) async {
    final ctx = TestContext(tester, {'GET /Items/m9': newFilm(9), 'GET /Items/m1': newFilm(1)});
    await ctx.start(phone: _phone, edges: _edges);
    openItem(tester.element(find.byType(HomeShell)), BaseItemDto(newFilm(9)));
    await ctx.settle();
    final page = tester.element(find.byType(DetailsScreen));
    unawaited(showItemMenu(page, BaseItemDto(newFilm(1))));
    await ctx.settle();
    final rows = _rows(tester);

    Navigator.of(page).removeRoute(ModalRoute.of(page)!);
    await ctx.settle();
    tester.view.physicalSize = Size(_phone.width, _phone.height - 100);
    await ctx.settle();

    expect(_rows(tester), rows);
    await ctx.finish();
  });
}
