import 'dart:async';

import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'cast_context.dart';
import 'harness.dart';

/// Somebody with a phone, whose film plays on a Chromecast.
Future<CastContext> _start(WidgetTester tester) async {
  final ctx = CastContext(tester);
  await ctx.begin(phone: const Size(400, 800));
  await ctx.cast();

  await ctx.play(newFilm(1));
  await ctx.settle(const Duration(seconds: 3));
  expect(ctx.playing, 'm1');
  return ctx;
}

/// Whose sign-ins the server was told to end, one after the other.
List<String?> _findEnded(CastContext ctx) => [
  for (final request in ctx.server.to('/Sessions/Logout'))
    RegExp('Token="([^"]*)"').firstMatch(request.headers['Authorization']!)?[1],
];

void main() {
  testWidgets('a film on a Chromecast ends with the sign-in, and before it', (tester) async {
    final ctx = await _start(tester);

    unawaited(ctx.session.signOut());
    await ctx.leave();

    expect(ctx.playing, isNull);
    expect(_findEnded(ctx), ['cast-token', 't1']);
    expect(ctx.platform.store.read('s1/u1/cast'), isNull);
    expect(ctx.device.lines, 0);
  });

  testWidgets('so does that of somebody who was here before', (tester) async {
    final ctx = await _start(tester);
    final accounts = ctx.services.accounts;
    await accounts.signIn(
      Account(serverId: 's1', serverName: 'Home', userId: 'u2', userName: 'Ann', token: 't2'),
      address: Uri.parse('http://server'),
    );
    await ctx.leave();
    expect((ctx.playing, ctx.device.lines), ('m1', 0));

    unawaited(ctx.services.signOut(accounts.find('s1/u1')!));
    await ctx.leave();

    expect(ctx.playing, isNull);
    expect(_findEnded(ctx), ['cast-token', 't1']);
    await ctx.finish();
  });

  testWidgets('a Chromecast that does not answer keeps nobody from leaving', (tester) async {
    final ctx = await _start(tester);
    ctx.device.isStuck = true;

    unawaited(ctx.session.signOut());
    await ctx.leave();

    expect(ctx.services.accounts.all.value, isEmpty);
    await ctx.finish();
  });

  testWidgets('a report about it names no address and no token', (tester) async {
    final ctx = await _start(tester);

    ctx.journal.add('cast-token at 192.168.1.7, server at 192.168.1.2');

    expect('${ctx.journal}', contains('… at server, server at server'));
    await ctx.finish();
  });
}
