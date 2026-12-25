import 'package:client/icons.dart';
import 'package:client/screens/home_shell.dart';
import 'package:client/screens/requests/season_choice.dart';
import 'package:core/core.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fingers.dart';
import 'harness.dart';
import 'outside.dart';

/// Nobody has to approve what they ask for, except in 4K.
const _trusted = SeerrPerson(id: 1, serverUserId: 'u1', permissions: 32 + 128);

/// The window, open over the home screen.
class _Window {
  _Window._(this.ctx, this._answer);

  static Future<_Window> open(
    WidgetTester tester, {
    int count = 5,
    bool hasSpecials = false,
    Map<int, Standing> standings = const {},
    Map<int, Standing> standings4k = const {},
    Allowance allowance = const Allowance(),
    List<int> ticked = const [],
    SeerrPerson person = me,
    bool canAsk4k = false,
    int zoom = DisplayZoom.usual,
    Size? screen,
    Size? phone,
  }) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(window: screen, phone: phone);
    if (phone != null) {
      ctx.services.hands!.useFinger();
    }
    ctx.services.zoomOf(ctx.session).value = zoom;
    final answer = chooseSeasons(
      tester.element(find.byType(HomeShell)),
      title: OutsideTitle(
        item: newOutsideSeries(),
        seasons: [
          for (var number = 1; number < count; number++) newOutsideSeason(number),
          newOutsideSeason(count, release: DateTime.utc(2099, 3, 5)),
          if (hasSpecials) newOutsideSeason(0),
        ],
        normal: Report(seasons: standings),
        in4k: Report(seasons: standings4k),
      ),
      me: person,
      allowance: allowance,
      ticked: ticked,
      canAsk4k: canAsk4k,
    );
    await ctx.settle();
    return _Window._(ctx, answer);
  }

  final TestContext ctx;
  final Future<SeasonAnswer?> _answer;

  WidgetTester get _tester => ctx.tester;

  /// Whether the line that says [text] has a tick. Null for one that cannot be ticked.
  bool? isTicked(String text) {
    final row = find.ancestor(of: find.text(text), matching: find.byType(Row)).first;
    final icons = _tester.widgetList<Icon>(find.descendant(of: row, matching: find.byType(Icon)));
    return switch (icons.firstOrNull?.icon) {
      AppIcons.ticked => true,
      AppIcons.unticked => false,
      _ => null,
    };
  }

  /// Ends the test with what was chosen.
  Future<String?> finish() async {
    final answer = await _answer;
    await ctx.finish();
    return answer == null ? null : '${answer.seasons.join(' ')}${answer.is4k ? ' in 4K' : ''}';
  }
}

void main() {
  testWidgets('has nothing ticked at first, and takes everything in three presses', (tester) async {
    final window = await _Window.open(tester, hasSpecials: true, standings: const {2: Standing.there});
    final ctx = window.ctx;

    expect(ctx.isHighlighted('All that are missing'), isTrue);
    expect(window.isTicked('Season 1'), isFalse);
    expect(find.text('Choose at least one season'), findsOneWidget);
    expect(find.text('Request'), findsNothing);
    await ctx.shoot('seasons');

    await ctx.press([select]);
    expect(window.isTicked('Season 1'), isTrue);
    expect(window.isTicked('Season 2'), isNull);
    expect(window.isTicked('Specials'), isFalse);
    expect(find.text('4 seasons'), findsOneWidget);
    expect(find.text('130 episodes'), findsOneWidget);
    await ctx.shoot('seasons-all');

    await ctx.press([right, select]);
    expect(await window.finish(), '1 3 4 5');
  });

  testWidgets('unticks everything with the same press', (tester) async {
    final window = await _Window.open(tester);

    await window.ctx.press([select, select]);

    expect(window.isTicked('Season 1'), isFalse);
    expect(find.text('Choose at least one season'), findsOneWidget);
    await window.ctx.back();
    expect(await window.finish(), isNull);
  });

  testWidgets('reaches the button from every season, and comes back to it', (tester) async {
    final window = await _Window.open(tester, count: 40);
    final ctx = window.ctx;

    await ctx.press([for (var i = 0; i < 30; i++) down, select, right]);
    expect(ctx.isHighlighted('Request'), isTrue);
    await ctx.shoot('seasons-many');
    await ctx.press([left]);
    expect(ctx.isHighlighted('Season 30'), isTrue);

    // It is the button again, not where the highlight was before.
    await ctx.press([right, down, left, right]);
    expect(ctx.isHighlighted('Request'), isTrue);
    await ctx.press([select]);
    expect(await window.finish(), '30');
  });

  testWidgets('offers only the way out while nothing is ticked', (tester) async {
    final window = await _Window.open(tester);

    await window.ctx.press([right]);
    expect(window.ctx.isHighlighted('Cancel'), isTrue);
    await window.ctx.press([select]);

    expect(await window.finish(), isNull);
  });

  testWidgets('says why a season cannot be had', (tester) async {
    final window = await _Window.open(
      tester,
      standings: const {1: Standing.there, 2: Standing.partlyThere, 3: Standing.waiting, 4: Standing.failed},
    );
    final ctx = window.ctx;

    for (final reason in [
      'Season 1 is in your library',
      "Season 2 is partly there. Single episodes can't be requested.",
      'Season 3 is requested',
      "Approved, but it couldn't be passed on.",
    ]) {
      await ctx.press([down, select]);
      expect(find.text(reason), findsOneWidget);
      await ctx.shoot('seasons-${reason.hashCode}');
    }
    // It is about the season that was pressed.
    await ctx.press([down]);
    expect(find.text("Approved, but it couldn't be passed on."), findsNothing);
    expect(find.text('Comes out on 5 March 2099'), findsOneWidget);
    await ctx.back();
    expect(await window.finish(), isNull);
  });

  testWidgets('says so when there is nothing left to ask for', (tester) async {
    final window = await _Window.open(tester, count: 1, standings: const {1: Standing.approved});
    expect(find.text('Those seasons are already there or requested'), findsOneWidget);

    await window.ctx.press([select]);

    expect(find.text('Those seasons are already there or requested'), findsOneWidget);
    expect(find.text('Choose at least one season'), findsNothing);
    await window.ctx.back();
    expect(await window.finish(), isNull);
  });

  group('with a limit', () {
    testWidgets('ticks the first ones that fit, and no more', (tester) async {
      final window = await _Window.open(tester, allowance: const Allowance(limit: 5, used: 3));
      final ctx = window.ctx;
      expect(find.text('2 of 5 seasons left'), findsOneWidget);

      await ctx.press([select]);
      expect(
        [for (var number = 1; number <= 5; number++) window.isTicked('Season $number')],
        [true, true, false, false, false],
      );
      expect(find.text("That's all you can request at the moment"), findsOneWidget);

      await ctx.press([down, down, down, select]);
      expect(window.isTicked('Season 3'), isFalse);
      await ctx.press([up, select, down, select]);
      expect(window.isTicked('Season 3'), isTrue);
      await ctx.press([right, select]);
      expect(await window.finish(), '1 3');
    });

    testWidgets('counts specials that someone ticked before the rest', (tester) async {
      final window = await _Window.open(tester, hasSpecials: true, allowance: const Allowance(limit: 2));
      final ctx = window.ctx;

      await ctx.press([
        for (var i = 0; i < 6; i++) down,
        select,
        for (var i = 0; i < 6; i++) up,
        select,
        right,
        select,
      ]);

      expect(await window.finish(), '0 1');
    });

    testWidgets('ticks nothing when nothing is left', (tester) async {
      final window = await _Window.open(tester, allowance: const Allowance(limit: 5, used: 5), ticked: const [2]);

      expect(window.ctx.isHighlighted('Season 2'), isTrue);
      expect(find.text("That's all you can request at the moment"), findsOneWidget);
      await window.ctx.press([select, up, up, select]);

      expect(find.text("That's all you can request at the moment"), findsOneWidget);
      expect(window.isTicked('All that are missing'), isFalse);
      expect(window.isTicked('Season 2'), isFalse);
      await window.ctx.back();
      expect(await window.finish(), isNull);
    });
  });

  testWidgets('needs two presses for a season chosen before', (tester) async {
    final window = await _Window.open(tester, ticked: const [3]);

    expect(window.ctx.isHighlighted('Request'), isTrue);
    await window.ctx.press([left]);
    expect(window.ctx.isHighlighted('Season 3'), isTrue);
    await window.ctx.press([right, select]);

    expect(await window.finish(), '3');
  });

  testWidgets('starts with the reason for a season that cannot be had', (tester) async {
    final window = await _Window.open(tester, ticked: const [3], standings: const {3: Standing.loading});

    expect(window.ctx.isHighlighted('Season 3'), isTrue);
    expect(find.text('Season 3 is requested'), findsOneWidget);
    await window.ctx.back();
    expect(await window.finish(), isNull);
  });

  testWidgets('knows 4K apart from the rest', (tester) async {
    final window = await _Window.open(
      tester,
      person: _trusted,
      canAsk4k: true,
      standings: const {1: Standing.there},
      standings4k: const {2: Standing.approved},
    );
    final ctx = window.ctx;

    await ctx.press([select]);
    expect(find.text("It'll be fetched right away. Nobody has to approve it."), findsOneWidget);
    expect((window.isTicked('Season 1'), window.isTicked('Season 2')), (null, true));
    await ctx.press([right, down, select]);
    expect(ctx.isHighlighted('In 4K'), isTrue);
    expect((window.isTicked('Season 1'), window.isTicked('Season 2')), (false, null));
    expect(find.text("It'll be fetched right away. Nobody has to approve it."), findsNothing);
    await ctx.shoot('seasons-4k');

    await ctx.press([up, select]);
    expect(await window.finish(), '3 4 5 in 4K');
  });

  // The last are windows of a computer.
  for (final (screen, zoom) in const [
    (null, DisplayZoom.usual),
    (null, 125),
    (Size(853, 480), 100),
    (Size(853, 480), 150),
    (Size(640, 360), 100),
    (Size(640, 360), 110),
  ]) {
    testWidgets('has room for everything it can say on ${screen ?? 'a TV'} at $zoom %', (tester) async {
      final window = await _Window.open(
        tester,
        count: 4,
        canAsk4k: true,
        person: _trusted,
        zoom: zoom,
        screen: screen,
        allowance: const Allowance(limit: 2),
        standings: const {2: Standing.partlyThere, 3: Standing.failed},
        standings4k: const {1: Standing.there, 2: Standing.partlyThere, 3: Standing.there, 4: Standing.loading},
      );
      final ctx = window.ctx;

      await ctx.press([down, select]);
      expect(find.text("It'll be fetched right away. Nobody has to approve it."), findsOneWidget);
      await ctx.shoot('seasons-room-${screen?.width}-$zoom');
      expect(tester.takeException(), isNull, reason: 'what happens to it');
      for (final name in ['All that are missing', 'Season 4']) {
        final text = find.descendant(of: find.text(name), matching: find.byType(RichText));
        expect(tester.renderObject<RenderParagraph>(text).didExceedMaxLines, isFalse, reason: name);
      }

      await ctx.press([down, select]);
      expect(find.text("Season 2 is partly there. Single episodes can't be requested."), findsOneWidget);
      await ctx.shoot('seasons-room-partly-${screen?.width}-$zoom');
      expect(tester.takeException(), isNull, reason: 'why a season cannot be had');

      await ctx.press([up, up, select]);
      expect(find.text("That's all you can request at the moment"), findsNothing);
      expect(tester.takeException(), isNull, reason: 'all of it');

      await ctx.press([right, down, select, left, down, down, select]);
      expect(find.text('Those seasons are already there or requested'), findsOneWidget);
      await ctx.shoot('seasons-room-none-${screen?.width}-$zoom');
      expect(tester.takeException(), isNull, reason: 'nothing left in 4K');
      await ctx.back();
      expect(await window.finish(), isNull);
    });
  }

  group('on a phone', () {
    const phone = Size(390, 844);

    Future<void> tap(_Window window, String text) async {
      await window.ctx.fingers.tap(window.ctx.tester.getCenter(find.text(text)));
      await window.ctx.settle();
    }

    testWidgets('is a sheet with its button in sight, that asks for what is ticked', (tester) async {
      final window = await _Window.open(tester, count: 14, phone: phone, allowance: const Allowance(limit: 9));
      expect(find.text('Choose at least one season').hitTestable(), findsOneWidget);
      expectTargets(tester);

      await tap(window, 'Choose at least one season');
      await tap(window, 'Season 2');
      await tap(window, 'Season 1');
      await tap(window, 'Season 2');
      expect(window.isTicked('Season 1'), isTrue);
      expect(window.isTicked('Season 2'), isFalse);
      await tap(window, 'Request');

      expect(await window.finish(), '1');
    });

    testWidgets('says why a season cannot be had', (tester) async {
      final window = await _Window.open(tester, phone: phone, standings: const {2: Standing.partlyThere});

      await tap(window, 'Season 2');

      expect(find.text("Season 2 is partly there. Single episodes can't be requested."), findsOneWidget);
      expect(window.isTicked('Season 2'), isNull);
      await window.ctx.back();
      expect(await window.finish(), isNull);
    });

    testWidgets('has no button where nothing is left to ask for', (tester) async {
      final window = await _Window.open(tester, count: 1, phone: phone, standings: const {1: Standing.there});

      expect(find.text('Those seasons are already there or requested'), findsOneWidget);
      expect(find.text('Choose at least one season'), findsNothing);
      expect(find.text('All that are missing'), findsNothing);
      await window.ctx.back();
      expect(await window.finish(), isNull);
    });

    testWidgets('goes with the keys from the seasons to 4K and to the button', (tester) async {
      final window = await _Window.open(tester, count: 2, phone: phone, canAsk4k: true, ticked: const [1]);

      await window.ctx.press([select]);
      expect(window.isTicked('In 4K'), isTrue);
      // Up to the list, all the way down in it, and on past 4K.
      await window.ctx.press([up, down, select, down, down, down]);
      expect(window.isTicked('Season 1'), isFalse);
      await window.ctx.press([up, up, up, select, down, down, down]);
      expect(window.ctx.isHighlighted('Request'), isTrue);
      await window.ctx.press([select]);

      expect(await window.finish(), '1 in 4K');
    });

    testWidgets('fits with the largest texts', (tester) async {
      final window = await _Window.open(tester, count: 12, phone: const Size(360, 640), canAsk4k: true, ticked: [1]);
      setDevice(tester, textScale: 2);
      await window.ctx.settle();

      expect(tester.takeException(), isNull);
      expect(find.text('Request').hitTestable(), findsOneWidget);
      await window.ctx.back();
      expect(await window.finish(), isNull);
    });
  });

  testWidgets('fits on the screen at the largest level', (tester) async {
    final window = await _Window.open(
      tester,
      count: 12,
      hasSpecials: true,
      canAsk4k: true,
      person: _trusted,
      zoom: 125,
      allowance: const Allowance(limit: 10, used: 3),
      standings: const {2: Standing.partlyThere, 3: Standing.loading},
    );

    await window.ctx.press([select, down, down, select]);
    await window.ctx.shoot('seasons-largest');

    expect(tester.takeException(), isNull);
    await window.ctx.back();
    expect(await window.finish(), isNull);
  });
}
