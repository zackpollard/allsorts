import 'package:client/components/artwork_image.dart';
import 'package:client/components/pressable.dart';
import 'package:client/screens/player/offer_view.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'harness.dart';
import 'music_server.dart';

const _edges = EdgeInsets.only(top: 47, bottom: 34);

void main() {
  Map<String, Object?> newEpisode(int number) => newFilm(
    number,
    extra: {'Type': 'Episode', 'Name': 'The one with a name that goes on for longer than a phone is wide'},
  );

  /// Near the end of an episode that has another one after it.
  Future<TestContext> watchToCredits(WidgetTester tester, {Size? phone}) async {
    final episodes = [newEpisode(1), newEpisode(2)];
    final ctx = TestContext(tester, {for (final episode in episodes) 'GET /Items/${episode['Id']}': episode});
    await ctx.start(phone: phone, edges: phone == null ? EdgeInsets.zero : _edges);
    ctx.session.player.playAll([for (final episode in episodes) BaseItemDto(episode)]).ignore();
    await ctx.settle();
    ctx.platform.player.sessions.last.position = const Duration(minutes: 89, seconds: 25);
    await ctx.settle();
    return ctx;
  }

  Future<TestContext> hearLastMinute(WidgetTester tester, {Size? phone}) async {
    final ctx = TestContext(tester, songAnswers);
    await ctx.start(phone: phone, edges: phone == null ? EdgeInsets.zero : _edges);
    await ctx.playSongs(1);
    ctx.session.player.sleep.stopIn(const Duration(seconds: 58));
    await ctx.settle();
    return ctx;
  }

  Rect card(TestContext ctx) =>
      ctx.placeOf(find.descendant(of: find.byType(OfferView), matching: find.byType(Container)).first);

  for (final (name, open) in [('the next episode', watchToCredits), ('more time to listen', hearLastMinute)]) {
    for (final phone in const [Size(390, 844), Size(320, 640)]) {
      testWidgets('the card for $name fits $phone with all of its buttons', (tester) async {
        final ctx = await open(tester, phone: phone);

        final place = card(ctx);
        expect((place.left, place.right), (16, phone.width - 16));
        for (final button in find.descendant(of: find.byType(OfferView), matching: find.byType(Pressable)).evaluate()) {
          final box = tester.getRect(find.byWidget(button.widget));
          expect(box.left, greaterThan(place.left));
          expect(box.right, lessThan(place.right));
        }
        await ctx.finish();
      });
    }

    testWidgets('the card for $name is as wide as ever on a TV, with its picture', (tester) async {
      final ctx = await open(tester);

      expect((card(ctx).width, card(ctx).right), (470, 1280 - 56));
      final picture = find.descendant(
        of: find.byType(OfferView),
        matching: find.byWidgetPredicate((widget) => widget is ArtworkImage || widget is Icon && widget.size == 44),
      );
      expect(picture, findsOneWidget);
      await ctx.finish();
    });
  }
}
