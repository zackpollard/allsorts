import 'package:client/components/item_card.dart';
import 'package:client/components/shelf_row.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'home_view_test.dart' show highlighted, newSections;

/// A home screen with a row for each of these libraries, `lib1` and on.
Map<String, Object?> newLibraries(int count, {String type = 'movies'}) => {
  'GET /UserViews': newPage([
    for (var i = 1; i <= count; i++)
      {'Id': 'lib$i', 'Name': 'Library $i', 'Type': 'CollectionFolder', 'CollectionType': type},
  ]),
};

/// How many rows of the home screen are built while [act] goes on, also those that were there before.
Future<int> countRows(Future<void> Function() act) =>
    countBuilt<ShelfRow>(act, where: (row) => row.findAncestorWidgetOfExactType<HomeView>() != null);

void main() {
  testWidgets('the rows stay as they are when the remote leaves them, and when something opens over them', (
    tester,
  ) async {
    final ctx = TestContext(tester, newLibraries(3));
    await ctx.start();
    await ctx.press([down]);
    // By now it has looked for rows that are missing.
    await ctx.settle(const Duration(seconds: 6));

    for (final (what, act) in [
      ('up to the bar', () => ctx.press([up, up])),
      ('down from it', () => ctx.press([down])),
      ('open a film', () => ctx.press([select])),
      ('back from it', ctx.back),
      ('open the menu of a card', () => ctx.hold(select)),
      ('back from it', ctx.back),
    ]) {
      expect(await countRows(act), 0, reason: what);
    }

    expect(highlighted(tester), 'Film 1');
    await ctx.finish();
  });

  testWidgets('only the row with what is on follows the clock', (tester) async {
    final now = tester.binding.clock.now();
    String at(int minutes) => now.add(Duration(minutes: minutes)).toUtc().toIso8601String();
    final ctx = TestContext(tester, {
      ...newLibraries(3),
      'GET /DisplayPreferences/usersettings': newSections(const ['livetv', 'latestmedia']),
      'GET /Users/Me': {
        'Id': 'u1',
        'Policy': {'EnableLiveTvAccess': true},
      },
      'GET /LiveTv/Programs/Recommended': newPage([
        {'Id': 'p', 'Name': 'News', 'Type': 'Program', 'StartDate': at(-15), 'EndDate': at(15)},
      ]),
    });
    await ctx.start();
    double progress() => tester.widget<ProgressLine>(find.byType(ProgressLine)).progress;
    expect(progress(), closeTo(0.5, 0.01));

    final others = await countBuilt<ShelfRow>(() async {
      for (var i = 0; i < 8; i++) {
        // Without a word from the server the line counts as lost, and everything is asked for again.
        ctx.socket.emit(SessionMessageType.keepAlive);
        await ctx.settle(const Duration(seconds: 30));
      }
    }, where: (row) => (row.widget as ShelfRow).title != 'On now');

    expect(progress(), closeTo(19 / 30, 0.04));
    expect(others, 0);
    await ctx.finish();
  });

  testWidgets('a row that is missing is not asked for behind another page', (tester) async {
    final ctx = TestContext(tester, {'GET /UserItems/Resume': const ServerUnreachable('')});
    await ctx.start();
    int asked() => ctx.server.to('/UserItems/Resume').length;
    await ctx.press([select]);
    expect(find.byType(DetailsScreen), findsOneWidget);
    final before = asked();

    await ctx.settle(const Duration(seconds: 20));
    expect(asked(), before);
    await ctx.back();
    await ctx.settle(const Duration(seconds: 5));

    expect(asked(), before + 1);
    await ctx.finish();
  });

  group('with many rows', () {
    /// Every library has films of its own, such as `Film 3 in 7`.
    Map<String, Object?> answers(int libraries) => {
      ...newLibraries(libraries),
      'GET /Items/Latest': (ApiRequest request) {
        final library = request.uri.queryParameters['parentId']!.substring('lib'.length);
        return [
          for (var i = 1; i <= 12; i++) newFilm(i, extra: {'Id': 'm$i-$library', 'Name': 'Film $i in $library'}),
        ];
      },
    };

    /// The remote on the third film of the ninth library.
    Future<TestContext> goDown(WidgetTester tester) async {
      final ctx = TestContext(tester, answers(12));
      await ctx.start();
      await ctx.press([for (var i = 0; i < 9; i++) down, right, right]);
      expect(highlighted(tester), 'Film 3 in 9');
      return ctx;
    }

    double top(WidgetTester tester) => tester.getTopLeft(find.text('New in Library 9')).dy;

    testWidgets('all are asked for at the start, and only those near the screen are built', (tester) async {
      final ctx = TestContext(tester, answers(12));

      final built = {
        for (final libraries in [3, 12]) libraries: 0,
      };
      for (final libraries in built.keys) {
        ctx.server.answers.addAll(newLibraries(libraries));
        ctx.server.requests.clear();
        await ctx.start();
        expect(ctx.server.to('/Items/Latest'), hasLength(libraries));
        built[libraries] = find.byType(ShelfRow, skipOffstage: false).evaluate().length;
        await ctx.finish();
      }

      expect(built[12], built[3]);
    });

    testWidgets('each row is where it was left', (tester) async {
      final ctx = await goDown(tester);

      await ctx.press([down, right, down, down]);
      await ctx.press([for (var i = 0; i < 3; i++) up]);
      expect(highlighted(tester), 'Film 3 in 9');
      await ctx.press([for (var i = 0; i < 8; i++) up]);
      expect(highlighted(tester), 'Film 1 in 1');
      await ctx.press([for (var i = 0; i < 9; i++) down]);

      expect(highlighted(tester), 'Film 2 in 10');
      await ctx.finish();
    });

    testWidgets('the same film keeps the remote and its place when a row comes or goes above it', (tester) async {
      final ctx = await goDown(tester);
      final before = top(tester);
      Future<void> change(List<Map<String, Object?>> started) async {
        ctx.server.answers['GET /UserItems/Resume'] = newPage(started);
        ctx.socket.emit(SessionMessageType.userDataChanged, {'UserDataList': <Object>[]});
        for (var frame = 0; frame < 40; frame++) {
          await tester.pump(const Duration(milliseconds: 100));
          expect((highlighted(tester), top(tester)), ('Film 3 in 9', before));
        }
      }

      await change(const []);
      await change([newFilm(20)]);

      await ctx.press([for (var i = 0; i < 9; i++) up]);
      expect(highlighted(tester), 'Film 20');
      await ctx.finish();
    });

    testWidgets('the remote is on the same film after a look at its page', (tester) async {
      final ctx = await goDown(tester);
      final before = top(tester);
      await ctx.press([select]);
      expect(find.byType(DetailsScreen), findsOneWidget);

      await ctx.back();

      expect((highlighted(tester), top(tester)), ('Film 3 in 9', before));
      await ctx.finish();
    });
  });
}
