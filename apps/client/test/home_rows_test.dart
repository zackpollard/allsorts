import 'package:client/components/shelf_row.dart';
import 'package:client/screens/details_screen.dart';
import 'package:client/screens/home_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'home_view_test.dart' show highlighted;

/// A home screen with a row for each of these libraries, `lib1` and on.
Map<String, Object?> newLibraries(int count) => {
  'GET /UserViews': newPage([
    for (var i = 1; i <= count; i++)
      {'Id': 'lib$i', 'Name': 'Library $i', 'Type': 'CollectionFolder', 'CollectionType': 'movies'},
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
}
