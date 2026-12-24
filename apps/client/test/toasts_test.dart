import 'package:client/components/toasts.dart';
import 'package:client/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _long = 'This recording could not be planned, because both tuners are busy with other recordings at that time.';

void main() {
  for (final (phone, edges) in const [
    (Size(390, 844), EdgeInsets.only(top: 47, bottom: 34)),
    (Size(320, 640), EdgeInsets.zero),
    (Size(844, 390), EdgeInsets.only(left: 59, right: 59, bottom: 21)),
  ]) {
    testWidgets('a long message is there from its first word on $phone', (tester) async {
      final ctx = TestContext(tester, const {});
      await ctx.start(phone: phone, edges: edges);

      ctx.services.toasts.show(const Toast(_long));
      await ctx.settle();

      final words = tester.getRect(find.text(_long));
      expect(words.left, greaterThan(edges.left + 16));
      expect(words.right, lessThan(phone.width - edges.right - 16));
      expect(tester.renderObject<RenderParagraph>(find.text(_long)).didExceedMaxLines, isFalse);
      await ctx.finish();
    });
  }

  testWidgets('a message on a TV is no wider than reads well, and stands at the end', (tester) async {
    final ctx = TestContext(tester, const {});
    await ctx.start();

    ctx.services.toasts
      ..show(const Toast('Short'))
      ..show(const Toast(_long));
    await ctx.settle();

    Rect boxOf(String text) => ctx.placeOf(find.ancestor(of: find.text(text), matching: find.byType(Container)).first);
    final (short, long) = (boxOf('Short'), boxOf(_long));
    expect((short.top, short.right), (32, 1280 - Sizes.gutter));
    expect(short.width, lessThan(200));
    expect((long.right, long.width), (short.right, 440));
    await ctx.finish();
  });
}
