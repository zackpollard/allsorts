import 'dart:async';

import 'package:client/components/item_card.dart';
import 'package:client/icons.dart';
import 'package:client/screens/requests/outside_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'outside.dart';
import 'outside_server.dart';
import 'seerr_server.dart';

void main() {
  final ours = {
    ...newFilm(1),
    'Name': 'Low Tide',
    'ProviderIds': {'Tmdb': '11'},
  };

  Future<TestContext> openRow(WidgetTester tester, OutsideServer server, {BaseItemDto? item}) async {
    final ctx = TestContext(tester, server.answers);
    await ctx.connectSeerr();
    await ctx.start();
    await ctx.openRow([item ?? newOutsideFilm()]);
    return ctx;
  }

  group('a card says in a sign and a word how it stands with', () {
    final cases = [
      ('something free', null, null, '2019'),
      ('something that waits', newMedia(2), AppIcons.schedule, 'Requested · 2019'),
      ('something approved', newMedia(3), AppIcons.schedule, 'Requested · 2019'),
      ('a download', newMedia(3, downloads: [halfThere]), AppIcons.onItsWay, 'On its way · 2019'),
      ('something partly there', newMedia(4), AppIcons.partlyThere, 'Partly there · 2019'),
      ('something there', newMedia(5), AppIcons.play, '2019'),
      ('something declined', newMedia(1, requests: [newRequestAnswer(3)]), null, '2019'),
      ('something blocked', newMedia(6), null, '2019'),
    ];
    for (final (name, media, sign, detail) in cases) {
      testWidgets(name, (tester) async {
        final ctx = await openRow(tester, OutsideServer(film: media));

        final signs = find.descendant(of: find.byType(ItemPicture), matching: find.byType(Icon));
        expect(tester.widgetList<Icon>(signs).map((icon) => icon.icon).where((icon) => icon != AppIcons.movie), [
          ?sign,
        ]);
        expect(find.text(detail), findsOneWidget);
        expect(find.byType(ProgressLine), sign == AppIcons.onItsWay ? findsOneWidget : findsNothing);
        await ctx.finish();
      });
    }
  });

  testWidgets('the sign for a film of our library is said, as no word below it is', (tester) async {
    final ctx = await openRow(tester, OutsideServer(film: newMedia(5)));

    expect(find.bySemanticsLabel(RegExp('In your library')), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('a card without a name has something to call it', (tester) async {
    final ctx = await openRow(
      tester,
      OutsideServer(),
      item: BaseItemDto.of(id: newOutsideFilm().id, type: BaseItemKind.movie),
    );

    expect(find.text('Unknown title'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('holding OK offers what its page does, and the sign follows', (tester) async {
    final server = OutsideServer();
    final ctx = await openRow(tester, server);

    await ctx.hold(select);
    expect(ctx.choices, ['Details', 'Request']);
    await ctx.press([down, select]);

    expect(server.sent, hasLength(1));
    expect(find.byIcon(AppIcons.schedule), findsOneWidget);
    expect(find.text('Requested · 2019'), findsOneWidget);
    await ctx.hold(select);
    expect(ctx.choices, ['Details', 'Take back']);
    await ctx.press([select]);
    expect(find.byType(OutsideScreen), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('the words follow as well when the answer comes after the menu has gone', (tester) async {
    final ctx = await openRow(tester, OutsideServer());
    final title = ctx.server.answers['GET /api/v1/movie/11']! as Object? Function(ApiRequest);
    await ctx.hold(select);
    final isThere = Completer<void>();
    ctx.server.answers['GET /api/v1/movie/11'] = (ApiRequest request) => isThere.future.then((_) => title(request));
    await ctx.press([down, select]);
    expect(find.text('2019'), findsOneWidget);

    isThere.complete();
    await ctx.settle();

    expect(find.byIcon(AppIcons.schedule), findsOneWidget);
    expect(find.text('Requested · 2019'), findsOneWidget);
    await ctx.finish();
  });

  testWidgets('without the service the menu still leads to the page', (tester) async {
    final ctx = await openRow(tester, OutsideServer());
    ctx.server.answers['GET /api/v1/movie/11'] = const ServerUnreachable('away');

    await ctx.hold(select);

    expect(ctx.choices, ['Details']);
    await ctx.finish();
  });

  testWidgets('play does nothing for what is not there', (tester) async {
    final server = OutsideServer();
    final ctx = await openRow(tester, server);

    await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

    expect(server.sent, isEmpty);
    expect(ctx.session.player.isIdle, isTrue);
    await ctx.finish();
  });

  testWidgets('what is there plays, and has the menu of the library', (tester) async {
    final ctx = await openRow(tester, OutsideServer(film: newMedia(5))..library = [ours]);

    await ctx.hold(select);
    expect(ctx.choices, containsAll(['Play', 'Details', 'Mark as watched']));
    await ctx.back();
    await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

    expect(ctx.session.player.isIdle, isFalse);
    await ctx.finish();
  });

  testWidgets('what is there but cannot be seen says so', (tester) async {
    final ctx = await openRow(tester, OutsideServer(film: newMedia(5)));

    await ctx.press([LogicalKeyboardKey.mediaPlayPause]);

    expect(find.text('There is nothing to play here'), findsOneWidget);
    await ctx.finish();
  });
}
