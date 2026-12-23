import 'package:client/constants.dart';
import 'package:client/screens/details_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  /// The sound that the server was asked to play each title with.
  List<(String, Object?)> asked(TestContext ctx) => [
    for (final request in ctx.server.requests)
      if (request.uri.pathSegments case ['Items', final id, 'PlaybackInfo'])
        (id, (request.body! as Map<String, Object?>)['AudioStreamIndex']),
  ];

  testWidgets('has a film ready once someone has stayed on its page for a moment', (tester) async {
    final ctx = await TestContext.onPageOf(tester, newFilm(2));
    expect(asked(ctx), [('m2', 1)]);
    ctx.server.requests.clear();

    await tester.sendKeyEvent(select);
    await tester.pump();

    expect(ctx.platform.player.sessions.single.log, contains('play'));
    expect(asked(ctx), isEmpty);
    expect(ctx.server.to('/Items/m2'), isEmpty);
    await ctx.finish();
  });

  testWidgets('asks nothing for a page that is only passed', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();
    await ctx.press([down, right]);

    await tester.sendKeyEvent(select);
    await tester.pump();
    await tester.pump(restDelay ~/ 2);
    expect(find.byType(DetailsScreen), findsOneWidget);
    await ctx.back();

    expect(asked(ctx), isEmpty);
    await ctx.finish();
  });

  testWidgets('has it ready with the sound that was chosen since', (tester) async {
    final ctx = await TestContext.onPageOf(tester, newFilm(2));

    await ctx.press([down, select, down, select]);

    expect(asked(ctx), [('m2', 1), ('m2', 2)]);
    await ctx.finish();
  });

  testWidgets('leaves it to the page in front, and to this one again when someone comes back', (tester) async {
    final ctx = await TestContext.onPageOf(tester, newFilm(2));
    await ctx.press([down, down, select]);
    expect(find.byType(DetailsScreen), findsOneWidget);
    expect(asked(ctx).last.$1, 'm50');
    ctx.server.requests.clear();

    ctx.session.library.markChanged();
    await ctx.settle();
    expect(ctx.server.to('/Items/m2'), hasLength(1), reason: 'the page behind only loads again');
    expect(ctx.server.to('/Items/m50'), hasLength(2));
    await ctx.back();

    expect(asked(ctx).last, ('m2', 1));
    await ctx.finish();
  });

  testWidgets('has the next episode ready on the page of a series', (tester) async {
    final episode = {...newFilm(7), 'Type': 'Episode', 'SeriesId': 's', 'ParentIndexNumber': 1, 'IndexNumber': 3};
    final ctx = await TestContext.onPageOf(
      tester,
      const {'Id': 's', 'Name': 'Series', 'Type': 'Series'},
      {
        'GET /Shows/NextUp': newPage([
          {...episode}..remove('MediaSources'),
        ]),
        'GET /Items/m7': episode,
      },
    );

    expect(asked(ctx), [('m7', 1)]);
    await ctx.finish();
  });
}
