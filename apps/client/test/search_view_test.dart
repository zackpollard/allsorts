import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/components/tv_keyboard.dart';
import 'package:client/scope.dart';
import 'package:client/screens/search_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'home_view_test.dart' show highlighted, titles;

void main() {
  /// Answers a search by kind. Suggestions are films from 80 on.
  Object? answer(ApiRequest request) {
    final query = request.uri.queryParameters;
    if (!query.containsKey('searchTerm')) {
      return newPage([for (var i = 80; i < 90; i++) newFilm(i)]);
    }

    return newPage([
      if (query['includeItemTypes'] == 'Movie' && !query['searchTerm']!.contains('b'))
        for (var i = 0; i < 3; i++) newFilm(i),
    ]);
  }

  Map<String, Object?> answers() => {
    'GET /Items': answer,
    'GET /Persons': (ApiRequest request) => newPage([
      if (!request.uri.queryParameters['searchTerm']!.contains('b')) {'Id': 'p1', 'Name': 'Ada Berg', 'Type': 'Person'},
    ]),
    'GET /Studios': newPage(const []),
    'GET /Items/p1': {'Id': 'p1', 'Name': 'Ada Berg', 'Type': 'Person'},
  };

  Future<TestContext> open(WidgetTester tester, [Map<String, Object?>? changes]) async {
    final ctx = TestContext(tester, {...answers(), ...?changes});
    await ctx.start();
    await ctx.press([up, left, select]);
    return ctx;
  }

  /// From A to the end of its row, and on to what is beside the keyboard.
  const toResults = [right, right, right, right, right, right];

  testWidgets('offers something to pick before anything is typed', (tester) async {
    final ctx = await open(tester);

    expect(titles(tester), ['Suggestions']);
    await ctx.press(toResults);
    expect(highlighted(tester), 'Film 80');

    await ctx.press([left]);
    await ctx.press([select]);
    expect(titles(tester), ['Films', 'People']);
    await ctx.finish();
  });

  testWidgets('shows a row for each kind found, and goes back to the keyboard with left', (tester) async {
    final ctx = await open(tester);

    await ctx.press([select]);
    expect(titles(tester), ['Films', 'People']);
    await ctx.press([...toResults, down]);
    expect(highlighted(tester), 'Ada Berg');
    await ctx.press([left]);
    await ctx.press([select]);

    expect(ctx.server.to('/Persons').last.uri.queryParameters['searchTerm'], 'af');
    await ctx.finish();
  });

  testWidgets('keeps the remote on the keyboard while there is nothing to go to', (tester) async {
    final ctx = await open(tester);

    await ctx.press([right, select]);
    expect(find.text('Nothing found for "b"'), findsOneWidget);
    await ctx.press(toResults);
    await ctx.press([select]);

    expect(ctx.server.to('/Persons').last.uri.queryParameters['searchTerm'], 'bf');
    await ctx.finish();
  });

  testWidgets('never shows the answer to an earlier term', (tester) async {
    final ctx = await open(tester);
    await ctx.press([select]);
    final asked = ctx.server.to('/Persons').length;

    await ctx.press([right, select]);

    expect(find.text('Nothing found for "ab"'), findsOneWidget);
    expect(find.byType(ItemCard), findsNothing);
    expect(ctx.server.to('/Persons'), hasLength(asked + 1));
    await ctx.finish();
  });

  testWidgets('offers earlier searches that led somewhere, and forgets them on request', (tester) async {
    final ctx = await open(tester);
    await ctx.press([select]);
    await ctx.press([...toResults, down, select]);
    await ctx.back();
    await ctx.press([left]);
    await ctx.press([down, down, down, down, down, down, select]);
    expect(titles(tester), ['Searched before', 'Suggestions']);

    await ctx.press([right]);
    await ctx.press([select]);
    expect(titles(tester), ['Films', 'People']);
    expect(highlighted(tester), 'Film 0');

    await ctx.press([left]);
    await ctx.press([select]);
    await ctx.press([right]);
    await ctx.press([right, select]);
    expect(titles(tester), ['Suggestions']);
    expect(highlighted(tester), 'Film 80');
    await ctx.finish();
  });

  testWidgets('leaves the remote where it went while an earlier search was on its way', (tester) async {
    final ctx = TestContext(tester, answers());
    await ctx.start();
    final held = ctx.server.answers['GET /UserViews'] = Completer<Object?>();
    await ctx.press([up, left, select]);
    SessionScope.of(tester.element(find.byType(SearchView))).preferences.rememberSearch('a');
    await ctx.settle();

    await ctx.press([...toResults, select]);
    await ctx.press([left]);
    held.complete(
      newPage([
        {'Id': 'films', 'CollectionType': 'movies'},
      ]),
    );
    await ctx.settle();

    expect(titles(tester), ['Films', 'People']);
    expect(highlighted(tester), isNull);
    await ctx.finish();
  });

  testWidgets('searches in one library first, and everywhere on request', (tester) async {
    final ctx = TestContext(tester, answers());
    await ctx.start();
    await ctx.press([up, right, select]);
    await ctx.press([up, right, right, right, right, right, right, select]);
    expect(find.byType(TvKeyboard), findsOneWidget);

    await ctx.press([select]);
    expect(titles(tester), ['Films']);
    expect(ctx.server.to('/Items').last.uri.queryParameters['parentId'], 'films');

    await ctx.press([down, down, down, down, down, down, down, right, select]);

    expect(titles(tester), ['Films', 'People']);
    expect(ctx.server.to('/Items').last.uri.queryParameters['parentId'], isNull);
    await ctx.press([right]);
    expect(highlighted(tester), 'Film 0');
    await ctx.finish();
  });

  testWidgets('can try again when the server did not answer', (tester) async {
    const gone = ServerUnreachable('');
    final ctx = await open(tester, {'GET /Items': gone, 'GET /Persons': gone, 'GET /Studios': gone});
    await ctx.press([select]);
    expect(find.text("Can't reach your server"), findsOneWidget);

    ctx.server.answers.addAll(answers());
    await ctx.press(toResults);
    await ctx.press([select]);

    expect(titles(tester), ['Films', 'People']);
    await ctx.finish();
  });
}
