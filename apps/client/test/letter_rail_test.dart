import 'package:client/components/item_card.dart';
import 'package:client/components/letter_rail.dart';
import 'package:client/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'music_server.dart';

const _phone = Size(390, 844);
const _upright = EdgeInsets.only(top: 47, bottom: 34);
const _lying = EdgeInsets.only(left: 59, right: 59, bottom: 21);

void main() {
  Future<TestContext> openFilms(WidgetTester tester, {Size? phone, Size? window, required EdgeInsets edges}) async {
    final ctx = TestContext(tester, const {});
    await ctx.start(phone: phone, window: window, edges: edges);
    await ctx.openPlace('Films');
    return ctx;
  }

  Future<TestContext> openAlbums(WidgetTester tester, {required Size phone, required EdgeInsets edges}) async {
    final ctx = TestContext(tester, MusicServer(albums: 60).all());
    await ctx.start(phone: phone, edges: edges);
    await ctx.openLibrary(tab: 1);
    return ctx;
  }

  Rect letters(TestContext ctx) => ctx.placeOf(find.byType(LetterRail));

  /// Where they are to be seen.
  Rect seen(TestContext ctx) => [
    for (final letter in find.descendant(of: find.byType(LetterRail), matching: find.byType(Text)).evaluate())
      ctx.placeOf(find.byElementPredicate((element) => element == letter)),
  ].reduce((all, letter) => all.expandToInclude(letter));

  List<Rect> cards(TestContext ctx) => [
    for (final card in find.byType(ItemCard).evaluate())
      ctx.placeOf(find.byElementPredicate((element) => element == card)),
  ];

  /// How many cards there are side by side.
  int columns(TestContext ctx) => cards(ctx).where((card) => card.top == cards(ctx).first.top).length;

  for (final (name, open, phone, edges) in [
    ('films', openFilms, _phone, _upright),
    ('films', openFilms, _phone.flipped, _lying),
    ('films', openFilms, const Size(820, 1180), const EdgeInsets.only(top: 24, bottom: 20)),
    ('albums', openAlbums, _phone.flipped, _lying),
  ]) {
    testWidgets('the letters beside $name are clear of the edges of $phone, and of the list', (tester) async {
      final ctx = await open(tester, phone: phone, edges: edges);

      final place = letters(ctx);
      expect(place.right, lessThanOrEqualTo(phone.width - edges.right));
      expect(place.bottom, lessThanOrEqualTo(phone.height - edges.bottom));
      for (final card in cards(ctx)) {
        expect(card.right, lessThan(seen(ctx).left));
      }
      await ctx.finish();
    });
  }

  for (final phone in const [_phone, Size(360, 640)]) {
    testWidgets('leave room for three posters side by side on $phone', (tester) async {
      final ctx = await openFilms(tester, phone: phone, edges: _upright);

      expect(columns(ctx), 3);
      await ctx.finish();
    });
  }

  for (final (name, window, end) in const [('a TV', null, 4.0), ('a computer', Size(1280, 800), 16.0)]) {
    testWidgets('are in the margin of $name, where the list needs no room for them', (tester) async {
      final ctx = await openFilms(tester, window: window, edges: EdgeInsets.zero);

      expect((letters(ctx).right, letters(ctx).width), (1280 - end, 48));
      expect((cards(ctx).first.left, columns(ctx)), (Sizes.gutter, 7));
      await ctx.finish();
    });
  }
}
