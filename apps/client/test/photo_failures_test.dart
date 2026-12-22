import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';
import 'photos_test.dart' show PhotoServer, openLibrary, shown;

void main() {
  testWidgets('leaves the remote on the button that tries again', (tester) async {
    final server = PhotoServer();
    final ctx = await openLibrary(tester, server: server)
      ..servePictures();
    ctx.server.answers['GET /Items'] = 500;
    await ctx.press([up, select]);
    await ctx.settle(const Duration(seconds: 6));
    expect(ctx.isHighlighted('Try again'), isTrue);

    ctx.server.answers['GET /Items'] = server.answer;
    await ctx.press([select]);

    expect(shown(tester), 'Photo 1');
    await ctx.press([right]);
    expect(shown(tester), 'Photo 2');
    await ctx.finish();
  });
}
