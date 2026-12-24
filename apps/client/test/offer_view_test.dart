import 'package:client/components/artwork_image.dart';
import 'package:client/components/pressable.dart';
import 'package:client/icons.dart';
import 'package:client/screens/player/hand_buttons.dart';
import 'package:client/screens/player/offer_view.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jellyfin_api/jellyfin_api.dart';

import 'fingers.dart';
import 'harness.dart';
import 'music_server.dart';

const _edges = EdgeInsets.only(top: 47, bottom: 34);

void main() {
  /// A film that begins with an intro, which ends after a minute.
  Map<String, Object?> newFilmWithIntro() {
    final source = (newFilm(1)['MediaSources']! as List).cast<Map<String, Object?>>().single;
    return newFilm(
      1,
      extra: {
        'MediaSources': [
          {...source, 'HasSegments': true},
        ],
      },
    );
  }

  /// Plays it with nothing on the screen but the offer to skip the intro.
  Future<TestContext> playIntro(WidgetTester tester, {Size? phone, EdgeInsets edges = EdgeInsets.zero}) async {
    final film = newFilmWithIntro();
    final ctx = TestContext(tester, {
      'GET /Items/m1': film,
      'POST /Items/m1/PlaybackInfo': {'PlaySessionId': 'p', 'MediaSources': film['MediaSources']},
      'GET /MediaSegments/source1': newPage([
        {'Id': 'intro', 'Type': 'Intro', 'StartTicks': 0, 'EndTicks': const Duration(minutes: 1).inTicks},
      ]),
    });
    await ctx.start(phone: phone, edges: edges);
    await ctx.play(film);
    await ctx.settle(const Duration(seconds: 6));
    ctx.platform.player.sessions.last.position = const Duration(seconds: 10);
    await ctx.settle();
    expect(find.byIcon(phone == null ? AppIcons.more : AppIcons.cast), findsNothing, reason: 'the controls are gone');
    return ctx;
  }

  Rect skipButton(TestContext ctx) =>
      ctx.placeOf(find.ancestor(of: find.text('Skip intro'), matching: find.byType(Pressable)));

  for (final (phone, edges, place) in const [
    (Size(390, 844), _edges, Offset(378, 47 + 219.375 - 12)),
    (Size(390, 844), EdgeInsets.zero, Offset(378, 219.375 - 12)),
    (Size(844, 390), EdgeInsets.only(left: 59, right: 59, bottom: 21), Offset(844 - 59 - 20, 390 - 21)),
  ]) {
    testWidgets('the button to skip is at the lower right of the picture on $phone with $edges', (tester) async {
      final ctx = await playIntro(tester, phone: phone, edges: edges);

      expect(skipButton(ctx).bottomRight, offsetMoreOrLessEquals(place));
      await ctx.finish();
    });
  }

  testWidgets('the button to skip stands where it did on a TV', (tester) async {
    final ctx = await playIntro(tester);

    expect(skipButton(ctx).bottomRight, const Offset(1280 - 56, 720 - 56));
    await ctx.finish();
  });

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

  for (final phone in const [Size(390, 844), Size(320, 640)]) {
    testWidgets('the card for more time to listen fits $phone with all of its buttons', (tester) async {
      final ctx = await hearLastMinute(tester, phone: phone);

      final place = card(ctx);
      expect((place.left, place.right), (16, phone.width - 16));
      for (final button in find.descendant(of: find.byType(OfferView), matching: find.byType(Pressable)).evaluate()) {
        final box = tester.getRect(find.byWidget(button.widget));
        expect(box.left, greaterThan(place.left));
        expect(box.right, lessThan(place.right));
      }
      await ctx.finish();
    });

    testWidgets('the next episode is one white button on the picture of $phone, and can be sent away', (tester) async {
      final ctx = await watchToCredits(tester, phone: phone);
      final offer = find.byType(WhiteOffer);

      expect(find.descendant(of: offer, matching: find.text('Next episode')), findsOneWidget);
      expect(find.descendant(of: offer, matching: find.textContaining('Up next in')), findsOneWidget);
      expect(tester.getRect(offer).left, greaterThan(0));
      expectTargets(tester);
      await ctx.fingers.tap(tester.getCenter(find.descendant(of: offer, matching: find.byIcon(AppIcons.close))));
      await ctx.settle();

      expect(offer, findsNothing);
      expect(ctx.session.player.queue.state.value.index, 0);
      await ctx.finish();
    });
  }

  for (final (name, open) in [('the next episode', watchToCredits), ('more time to listen', hearLastMinute)]) {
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
