import 'dart:async';

import 'package:client/components/desk_field.dart';
import 'package:client/components/desk_text.dart';
import 'package:client/components/item_card.dart';
import 'package:client/components/way_back.dart';
import 'package:client/constants.dart';
import 'package:client/icons.dart';
import 'package:client/screens/search_view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';

const _phone = Size(390, 844);
const _edges = EdgeInsets.only(top: 47, bottom: 34);

/// Something of each kind has a name with an "a", and nothing one with a "z". Suggestions are films from 80 on.
Object? _answer(ApiRequest request) {
  final asked = request.uri.queryParameters;
  final term = asked['searchTerm'];
  if (term == null) {
    return newPage([for (var i = 80; i < 90; i++) newFilm(i)]);
  }

  return newPage([
    if (!term.contains('z'))
      for (var i = 0; i < 12; i++) {'Id': '$term$i', 'Name': '$term $i', 'Type': asked['includeItemTypes']},
  ]);
}

void main() {
  Future<TestContext> open(
    WidgetTester tester, {
    Size phone = _phone,
    EdgeInsets edges = _edges,
    double textScale = 1,
    Map<String, Object?> answers = const {},
    Future<void> Function(TestContext ctx)? before,
  }) async {
    final ctx = TestContext(tester, {
      'GET /Items': _answer,
      'GET /Persons': newPage(const []),
      'GET /Studios': newPage(const []),
      'GET /UserViews': newPage([
        {'Id': 'films', 'Name': 'Films', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
        {'Id': 'series', 'Name': 'Series', 'Type': 'CollectionFolder', 'CollectionType': 'tvshows'},
        {'Id': 'tv', 'Name': 'Live TV', 'Type': 'UserView', 'CollectionType': 'livetv'},
      ]),
      ...answers,
    });
    await ctx.start(phone: phone, edges: edges, textScale: textScale);
    ctx.services.hands!.useFinger();
    await before?.call(ctx);
    await ctx.fingers.tap(tester.getCenter(find.text('Search').last));
    await ctx.settle();
    return ctx;
  }

  Future<void> tap(TestContext ctx, Finder what) async {
    await ctx.fingers.tap(ctx.tester.getCenter(what));
    await ctx.settle();
  }

  Future<void> type(TestContext ctx, String text) async {
    ctx.tester.testTextInput.enterText(text);
    await ctx.settle();
  }

  String typed(WidgetTester tester) => tester.widget<DeskField>(find.byType(DeskField)).controller.text;

  Iterable<Uri> searches(TestContext ctx) => ctx.server
      .to('/Items')
      .map((request) => request.uri)
      .where((uri) => uri.queryParameters.containsKey('searchTerm'));

  List<String> rows(WidgetTester tester) => [
    for (final name in ['Films', 'Series', 'Episodes', 'On TV', 'Channels'])
      if (find.descendant(of: find.byType(SearchView), matching: find.text(name)).evaluate().isNotEmpty) name,
  ];

  testWidgets('has the keyboard from the first moment, at the top of the page', (tester) async {
    final ctx = await open(tester);

    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.testTextInput.setClientArgs!['inputAction'], 'TextInputAction.search');
    expect(ctx.placeOf(find.byType(DeskField)).top, lessThan(_edges.top + 10));
    expect(find.text('Suggestions'), findsOneWidget);
    expectTargets(tester);
    await ctx.finish();
  });

  testWidgets('finds things by kind while someone types, what is on TV among them', (tester) async {
    final ctx = await open(tester);

    await type(ctx, 'a');

    expect(rows(tester), containsAll(['Films', 'Series']));
    expect(tester.testTextInput.isVisible, isTrue, reason: 'someone may go on typing');
    expect(find.text('a 0'), findsWidgets);
    expectTargets(tester);
    await ctx.finish();
  });

  testWidgets('says so when nothing is found, and leaves what was typed', (tester) async {
    final ctx = await open(tester);

    await type(ctx, 'z');

    expect(find.text('Nothing found for "z"'), findsOneWidget);
    expect(typed(tester), 'z');
    await ctx.finish();
  });

  testWidgets('never shows an answer that comes after a newer one', (tester) async {
    final late = Completer<Object?>();
    final ctx = await open(
      tester,
      answers: {
        'GET /Items': (ApiRequest request) =>
            request.uri.queryParameters['searchTerm'] == 'a' ? late.future : _answer(request),
      },
    );
    await type(ctx, 'a');
    await type(ctx, 'ab');

    late.complete(newPage([newFilm(1)]));
    await ctx.settle();

    expect(find.text('ab 0'), findsWidgets);
    expect(find.text('Film 1'), findsNothing);
    await ctx.finish();
  });

  testWidgets('asks only for what was typed when the finger rests', (tester) async {
    final ctx = await open(tester);

    for (final text in ['a', 'am', 'amb']) {
      tester.testTextInput.enterText(text);
      await tester.pump(searchDelay ~/ 2);
    }
    await ctx.settle();

    expect({for (final search in searches(ctx)) search.queryParameters['searchTerm']}, {'amb'});
    await ctx.finish();
  });

  testWidgets('puts the keyboard away when someone scrolls, and has it again with a tap', (tester) async {
    final ctx = await open(tester);
    await type(ctx, 'a');

    await ctx.fingers.pull(const Offset(200, 500), const Offset(200, 300));
    await ctx.settle();
    expect(DeskText.inUse, isNull);
    expect(find.text('a 0'), findsWidgets);
    expect(typed(tester), 'a');
    await tap(ctx, find.byType(DeskField));

    expect(DeskText.inUse, isNotNull);
    await ctx.finish();
  });

  testWidgets('is found as it was left, and with the keyboard only when nothing was typed', (tester) async {
    final ctx = await open(tester);
    Future<void> leaveAndComeBack() async {
      await tap(ctx, find.text('Libraries').last);
      expect(DeskText.inUse, isNull);
      await tap(ctx, find.text('Search').last);
    }

    await leaveAndComeBack();
    expect(DeskText.inUse, isNotNull);
    await type(ctx, 'a');
    await leaveAndComeBack();

    expect(DeskText.inUse, isNull);
    expect(typed(tester), 'a');
    expect(find.text('a 0'), findsWidgets);
    await ctx.finish();
  });

  testWidgets('is emptied by the button in the field, which is there only for something', (tester) async {
    final ctx = await open(tester);
    final empty = find.descendant(of: find.byType(DeskField), matching: find.byIcon(AppIcons.close));
    expect(empty, findsNothing);
    await type(ctx, 'a');

    await tap(ctx, empty);

    expect(typed(tester), isEmpty);
    expect(find.text('Suggestions'), findsOneWidget);
    expect(DeskText.inUse, isNotNull);
    expect(empty, findsNothing);
    await ctx.finish();
  });

  testWidgets('is emptied by a second press on its place', (tester) async {
    final ctx = await open(tester);
    await type(ctx, 'a');

    await tap(ctx, find.text('Search').last);

    expect(typed(tester), isEmpty);
    expect(tester.testTextInput.isVisible, isTrue);
    await ctx.finish();
  });

  testWidgets('offers what led somewhere before', (tester) async {
    final ctx = await open(tester);
    await type(ctx, 'a');
    await tap(ctx, find.byType(ItemCard).first);
    await ctx.back();
    await tap(ctx, find.text('Search').last);

    expect(find.text('Searched before'), findsOneWidget);
    await tap(ctx, find.text('a').hitTestable());

    expect(typed(tester), 'a');
    expect(find.text('a 0'), findsWidgets);
    await ctx.finish();
  });

  group('where to look', () {
    Future<void> visit(TestContext ctx, String library) async {
      await tap(ctx, find.text('Libraries').last);
      await tap(ctx, find.text(library).first);
      await ctx.back();
    }

    Future<void> visitSeries(TestContext ctx) => visit(ctx, 'Series');

    testWidgets('is everywhere for someone who comes from no library', (tester) async {
      final ctx = await open(tester);

      expect(find.text('Everywhere'), findsNothing);
      await ctx.finish();
    });

    testWidgets('can be the library someone came from', (tester) async {
      final ctx = await open(tester, before: visitSeries);
      expect(find.text('Everywhere'), findsOneWidget);
      await type(ctx, 'a');
      expect(rows(tester), contains('Films'));

      await tap(ctx, find.text('In Series'));

      expect(rows(tester), isNot(contains('Films')));
      expect(searches(ctx).last.queryParameters['parentId'], 'series');
      expect(typed(tester), 'a');
      await tap(ctx, find.text('Everywhere'));
      expect(rows(tester), contains('Films'));
      await ctx.finish();
    });

    testWidgets('can be the one that was opened last, beside the one in use', (tester) async {
      final ctx = await open(tester, before: (ctx) => visit(ctx, 'Films'));
      await tap(ctx, find.text('In Films'));
      await visit(ctx, 'Series');
      await tap(ctx, find.text('Search').last);
      expect(find.text('In Films'), findsOneWidget);

      await type(ctx, 'a');
      await tap(ctx, find.text('In Series'));

      expect(searches(ctx).last.queryParameters['parentId'], 'series');
      expect(find.text('In Films'), findsNothing);
      await ctx.finish();
    });

    testWidgets('is that library first for whoever searches from its page', (tester) async {
      final ctx = await open(tester);
      await ctx.openPlace('Libraries');
      ctx.services.hands!.useFinger();
      await tap(ctx, find.text('Series').first);
      await tap(ctx, find.byIcon(AppIcons.more));
      await tap(ctx, find.text('Search').last);

      expect(tester.testTextInput.isVisible, isTrue);
      final field = ctx.placeOf(find.byType(DeskField).last);
      expect(field.top, lessThan(_edges.top + 10));
      expect(field.left, greaterThan(48));
      expect(field.center.dy, ctx.placeOf(find.byType(BackArrow)).center.dy);
      await type(ctx, 'a');

      expect(searches(ctx).map((search) => search.queryParameters['parentId']).toSet(), {'series'});
      expectTargets(tester);
      await ctx.finish();
    });

    testWidgets('is reached with the keys below the field', (tester) async {
      final ctx = await open(tester, before: visitSeries);

      await ctx.press([down, right, select]);
      await ctx.press([down]);
      expect(tester.widgetList<ItemCard>(find.byType(ItemCard)).where((card) => card.isFocused), hasLength(1));
      await ctx.press([up, up]);
      expect(DeskText.inUse, isNotNull);
      await ctx.type('a');

      expect(searches(ctx).last.queryParameters['parentId'], 'series');
      await ctx.finish();
    });
  });

  group('with keys, past the button that empties the field,', () {
    Future<TestContext> openFilms(WidgetTester tester, Size size) async {
      final ctx = await open(
        tester,
        phone: size,
        before: (ctx) async {
          await tap(ctx, find.text('Libraries').last);
          await tap(ctx, find.text('Films').first);
          await ctx.back();
        },
      );
      ctx.services.hands!.useKeys();
      await ctx.type('ab');
      await ctx.press([right]);
      return ctx;
    }

    testWidgets('the choice of library is beside it on a phone on its side', (tester) async {
      final ctx = await openFilms(tester, _phone.flipped);

      await ctx.press([right, right, select]);
      expect(searches(ctx).last.queryParameters['parentId'], 'films');
      await ctx.press([left, left]);

      expect(DeskText.inUse, isNotNull);
      expect(typed(tester), 'ab');
      await ctx.finish();
    });

    testWidgets('it is below on a phone held upright', (tester) async {
      final ctx = await openFilms(tester, _phone);

      await ctx.press([down, right, select]);

      expect(searches(ctx).last.queryParameters['parentId'], 'films');
      await ctx.finish();
    });
  });

  for (final (size, edges, textScale) in [
    (const Size(360, 640), const EdgeInsets.symmetric(vertical: 24), 1.0),
    (_phone.flipped, const EdgeInsets.only(left: 59, right: 59, bottom: 21), 1.0),
    (_phone, _edges, 2.0),
  ]) {
    testWidgets('fits on $size with texts of $textScale', (tester) async {
      final ctx = await open(tester, phone: size, edges: edges, textScale: textScale);

      await type(ctx, 'a');

      expect(tester.takeException(), isNull);
      expect(find.text('a 0').hitTestable(), findsWidgets);
      expectTargets(tester);
      await ctx.finish();
    });
  }
}
