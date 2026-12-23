import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _end = 'DELETE /Videos/ActiveEncodings';

/// Someone watches a film that the server converts, and takes long to stop doing so.
Future<TestContext> _start(WidgetTester tester, Completer<Object?> ending) async {
  final source = {
    ...(newFilm(1)['MediaSources']! as List<Object?>).single! as Map<String, Object?>,
    'SupportsDirectPlay': false,
    'TranscodingUrl': '/videos/m1/master.m3u8',
  };
  final ctx = TestContext(tester, {
    'POST /Items/m1/PlaybackInfo': {
      'PlaySessionId': 'p',
      'MediaSources': [source],
    },
    'POST /Sessions/Logout': 204,
    _end: ending,
  });
  await ctx.start();
  await ctx.play(newFilm(1));
  return ctx;
}

List<String> _sent(TestContext ctx) => [
  for (final request in ctx.server.requests)
    if (const {'/Sessions/Playing/Stopped', '/Videos/ActiveEncodings', '/Sessions/Logout'}.contains(request.uri.path))
      '${request.method} ${request.uri.path}',
];

void main() {
  testWidgets('the place in a converted film leaves at once when the TV hides the app', (tester) async {
    final ending = Completer<Object?>();
    final ctx = await _start(tester, ending);

    hideApp(tester);
    await tester.pump();
    expect(_sent(ctx).first, 'POST /Sessions/Playing/Stopped');
    await ctx.settle();

    expect(_sent(ctx), ['POST /Sessions/Playing/Stopped', _end]);
    ending.complete();
    await ctx.finish();
  });

  for (final (name, isEnded) in [
    ('the server hears of the end of a conversion before the sign-in ends', true),
    ('a conversion that does not end does not keep someone signed in', false),
  ]) {
    testWidgets(name, (tester) async {
      final ending = Completer<Object?>();
      final ctx = await _start(tester, ending);

      unawaited(ctx.session.signOut());
      await ctx.settle();
      expect(_sent(ctx), ['POST /Sessions/Playing/Stopped', _end]);
      isEnded ? ending.complete() : await ctx.settle(lastReportLimit);
      await ctx.settle();

      expect(_sent(ctx).last, 'POST /Sessions/Logout');
      await ctx.finish();
    });
  }
}
