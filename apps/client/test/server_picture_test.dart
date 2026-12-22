import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  testWidgets('a picture that failed is asked for again once the server can be reached', (tester) async {
    final ctx = TestContext(tester, {
      'GET /Items/Latest': [
        newFilm(
          1,
          extra: const {
            'ImageTags': {'Primary': 'tag'},
          },
        ),
      ],
    });
    final pictures = ctx.servePictures()..isDown = true;
    await ctx.start();
    await ctx.settlePictures();
    int asked() => pictures.requests.where((uri) => uri.path.contains('/m1/')).length;
    bool isShown() => tester.widgetList<RawImage>(find.byType(RawImage)).any((picture) => picture.image != null);
    expect((asked(), isShown()), (1, false));

    await ctx.settle(retryDelay);
    await ctx.settlePictures();
    expect((asked(), isShown()), (2, false));

    pictures.isDown = false;
    await ctx.settle(retryDelay);
    await ctx.settlePictures();
    expect(isShown(), isTrue);
    final all = asked();
    await ctx.settle(retryDelay * 2);
    expect(asked(), all);
    await ctx.finish();
  });
}
