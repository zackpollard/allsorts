import 'dart:async';

import 'package:cast/cast.dart';
import 'package:core/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/cast/test/hex.dart';
import '../../../packages/cast/test/pretended_device.dart';
import '../../../packages/cast/test/pretended_jellyfin_page.dart';
import 'harness.dart';

const _den = (id: 'den', name: 'Den', model: '', address: '192.168.1.7', port: 8009, hasPicture: true);

/// Can be read, and shows nothing.
const _proof = '12130a097369676e61747572651206646576696365';

class _Ways implements Ways {
  @override
  String? findOwn({required String towards}) => '192.168.1.3';

  @override
  Future<List<String>> lookUp(String name) async => const ['192.168.1.2'];
}

/// Plays whatever it is asked for, and forgets what it hears.
class _Shelf implements PretendedJellyfin {
  @override
  Future<Json> getItem(String id) async => newFilm(int.parse(id.substring(1)));

  @override
  Future<PretendedStream> open(
    String id, {
    required int from,
    required int? bitrate,
    String? source,
    int? audio,
    int? subtitle,
  }) async => (address: '/videos/$id', source: id, run: id, audio: audio, subtitle: subtitle);

  @override
  Future<void> load(PretendedStream stream, {required double from}) async {}

  @override
  Future<void> report(String what, Json state) async {}

  @override
  void close() {}
}

/// Somebody with a phone, whose films play on a Chromecast.
Future<(TestContext, PretendedDevice)> _start(WidgetTester tester) async {
  final device = PretendedDevice(
    pages: {
      jellyfinCastPage: () => PretendedJellyfinPage(
        open: ({required address, required token, required name}) => _Shelf(),
        now: () => testNow(tester),
      ),
    },
  )..proof = hex(_proof);
  final ctx = TestContext(tester, {
    'POST /QuickConnect/Initiate': {'Code': 'code', 'Secret': 'secret'},
    'POST /QuickConnect/Authorize': true,
    'POST /Users/AuthenticateWithQuickConnect': {
      'AccessToken': 'cast-token',
      'User': {'Id': 'u1'},
    },
    'POST /Sessions/Logout': 204,
  })..castReach = (ways: _Ways(), open: (_) async => device.connect());
  await ctx.begin(phone: const Size(400, 800));

  final isCast = ctx.session.devices.cast(_den, mayTrust: () async => true);
  await ctx.settle(const Duration(seconds: 20));
  expect(await isCast, isTrue);

  await ctx.play(newFilm(1));
  await ctx.settle(const Duration(seconds: 3));
  expect(_playing(device), 'm1');
  return (ctx, device);
}

/// Time for whoever was here to be gone, and for the line to be cut, which is outside the test's clock.
Future<void> _leave(TestContext ctx) async {
  await ctx.settle(const Duration(seconds: 5));
  await ctx.settleMessages();
  await ctx.settle();
}

/// The film there would play on without us.
Future<void> _finish(TestContext ctx, PretendedDevice device) async {
  device.page!.end();
  await ctx.finish();
  await _leave(ctx);
}

String? _playing(PretendedDevice device) => (device.page as PretendedJellyfinPage?)?.itemId;

/// Whose sign-ins the server was told to end, one after the other.
List<String?> _findEnded(TestContext ctx) => [
  for (final request in ctx.server.to('/Sessions/Logout'))
    RegExp('Token="([^"]*)"').firstMatch(request.headers['Authorization']!)?[1],
];

void main() {
  testWidgets('a film on a Chromecast ends with the sign-in, and before it', (tester) async {
    final (ctx, device) = await _start(tester);

    unawaited(ctx.session.signOut());
    await _leave(ctx);

    expect(_playing(device), isNull);
    expect(_findEnded(ctx), ['cast-token', 't1']);
    expect(ctx.platform.store.read('s1/u1/cast'), isNull);
    expect(device.lines, 0);
  });

  testWidgets('so does that of somebody who was here before', (tester) async {
    final (ctx, device) = await _start(tester);
    final accounts = ctx.services.accounts;
    await accounts.signIn(
      Account(serverId: 's1', serverName: 'Home', userId: 'u2', userName: 'Ann', token: 't2'),
      address: Uri.parse('http://server'),
    );
    await _leave(ctx);
    expect((_playing(device), device.lines), ('m1', 0));

    unawaited(ctx.services.signOut(accounts.find('s1/u1')!));
    await _leave(ctx);

    expect(_playing(device), isNull);
    expect(_findEnded(ctx), ['cast-token', 't1']);
    await ctx.finish();
  });

  testWidgets('a Chromecast that does not answer keeps nobody from leaving', (tester) async {
    final (ctx, device) = await _start(tester);
    device.isStuck = true;

    unawaited(ctx.session.signOut());
    await _leave(ctx);

    expect(ctx.services.accounts.all.value, isEmpty);
    await _finish(ctx, device);
  });

  testWidgets('a report about it names no address and no token', (tester) async {
    final (ctx, device) = await _start(tester);

    ctx.journal.add('cast-token at 192.168.1.7, server at 192.168.1.2');

    expect('${ctx.journal}', contains('… at server, server at server'));
    await _finish(ctx, device);
  });
}
