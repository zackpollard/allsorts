import 'package:client/components/item_card.dart';
import 'package:client/icons.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'outside.dart';
import 'outside_server.dart';
import 'seerr_server.dart';

void main() {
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

  testWidgets('a card without a name has something to call it', (tester) async {
    final ctx = await openRow(
      tester,
      OutsideServer(),
      item: BaseItemDto.of(id: newOutsideFilm().id, type: BaseItemKind.movie),
    );

    expect(find.text('Unknown title'), findsOneWidget);
    await ctx.finish();
  });
}
