import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'accounts_test.dart' show newAccount;
import 'fakes.dart';

const _refused = RequestRejected(403, '/QuickConnect/Authorize');
const _ended = RequestRejected(401, '/QuickConnect/Authorize');
const _gone = ServerUnreachable('gone');

/// What a request says about who asks, such as `DeviceId`.
String? _read(ApiRequest request, String field) =>
    switch (RegExp('$field="([^"]*)"').firstMatch(request.headers['Authorization']!)?[1]) {
      final String value => Uri.decodeComponent(value),
      null => null,
    };

/// Lets devices in, one after the other: `cast-token-1`, `cast-token-2`.
class _Context {
  _Context({String userId = 'u1', Map<String, String> stored = const {}}) : account = newAccount(userId: userId) {
    stored.forEach((key, value) => unawaited(store.write(key, value)));
    server.answers.addAll({
      'POST /QuickConnect/Initiate': () => {'Code': 'code-${++_made}', 'Secret': 'secret-$_made'},
      'POST /QuickConnect/Authorize': true,
      'POST /Users/AuthenticateWithQuickConnect': _take,
      'POST /Sessions/Logout': 204,
    });
  }

  final server = FakeServer();
  final store = MemoryStore();
  final logger = MemoryLogger();
  final Account account;
  int _made = 0;
  late final sut = CastSignIn(
    client: server.client(token: account.token),
    account: account,
    store: store,
    logger: logger,
    onToken: secrets.add,
  );

  /// What it says may not be in a log.
  final secrets = <String>[];

  Object? _take(ApiRequest request) => {
    'AccessToken': (request.body! as Map<String, Object?>)['Secret'].toString().replaceFirst('secret', 'cast-token'),
    'User': {'Id': account.userId},
  };

  /// The server hears that a device may come in, or that it asks for its token, and nobody hears its answer.
  void lose(String path) => server.answers['POST $path'] = _gone;

  void answerAgain() =>
      server.answers.addAll({'POST /QuickConnect/Authorize': true, 'POST /Users/AuthenticateWithQuickConnect': _take});

  String? get kept => store.values['${account.id}/cast'];

  /// The sign-ins that the server was told to end.
  String get ended => server.to('/Sessions/Logout').map((request) => _read(request, 'Token')).join(' ');
}

void main() {
  _Context? last;
  _Context newContext({String userId = 'u1', String? own}) =>
      last = _Context(userId: userId, stored: {if (own != null) 's1/$userId/cast': own});

  // Whatever happens, a report about it can be shown to anybody.
  tearDown(
    () => expect([...?last?.logger.notes, ...?last?.logger.errors], everyElement(isNot(matches('token|secret|code-')))),
  );

  group('renew', () {
    test('has the person let in a device of another name and ID', () async {
      final ctx = newContext();

      expect(await ctx.sut.renew(name: 'Den'), 'cast-token-1');
      expect((ctx.sut.token, ctx.kept), ('cast-token-1', 'cast-token-1'));
      final [ask, allow, take] = ctx.server.requests;
      for (final request in [ask, take]) {
        expect((_read(request, 'Device'), _read(request, 'DeviceId')), ('Den', 'test-cast-u1'));
        expect(_read(request, 'Token'), isNull);
      }
      expect((_read(allow, 'DeviceId'), _read(allow, 'Token')), ('test', 't1'));
      expect(allow.uri.queryParameters, {'code': 'code-1'});
      expect(take.body, {'Secret': 'secret-1'});
      expect(ctx.ended, isEmpty);
    });

    test('has an ID for each person, always the same', () async {
      final ctx = newContext(userId: 'u2');
      await ctx.sut.renew(name: 'Den');

      expect(await ctx.sut.renew(name: 'Kitchen'), 'cast-token-2');
      expect(
        {for (final request in ctx.server.to('/QuickConnect/Initiate')) _read(request, 'DeviceId')},
        {'test-cast-u2'},
      );
      expect(ctx.kept, 'cast-token-2');
    });

    for (final (why, answers) in <(String, Map<String, Object?>)>[
      ('Quick Connect is off', {'POST /QuickConnect/Initiate': const RequestRejected(401, '/QuickConnect/Initiate')}),
      ('they may not have another device', {'POST /QuickConnect/Authorize': _refused}),
      ('the server gives nothing', {'POST /Users/AuthenticateWithQuickConnect': const <String, Object?>{}}),
    ]) {
      test('takes that of the person when $why, and ends the last one', () async {
        final ctx = newContext(own: 'old-token');
        ctx.server.answers.addAll(answers);

        expect(await ctx.sut.renew(name: 'Den'), 't1');
        expect((ctx.ended, ctx.kept), ('old-token', null));
      });
    }

    for (final (what, error) in [('ended their sign-in', _ended), ('cannot be reached', _gone)]) {
      test('fails when the server $what, and forgets nothing', () async {
        final ctx = newContext(own: 'old-token');
        ctx.server.answers['POST /QuickConnect/Authorize'] = error;

        await expectLater(ctx.sut.renew(name: 'Den'), throwsA(same(error)));
        expect((ctx.ended, ctx.kept, ctx.sut.token), ('', 'old-token', 'old-token'));
        ctx.server.answers['POST /QuickConnect/Authorize'] = true;
        expect(await ctx.sut.renew(name: 'Den'), 'cast-token-2');
      });
    }
  });

  group('token', () {
    test('comes from a device of its own, and that of the person from this one', () async {
      final ctx = newContext();
      expect(ctx.sut.deviceId, 'test');

      await ctx.sut.renew(name: 'Den');
      expect(ctx.sut.deviceId, 'test-cast-u1');
    });

    test('is that of the person until there is one, and asks nobody', () {
      final ctx = newContext();

      expect(ctx.sut.token, 't1');
      expect(ctx.server.requests, isEmpty);
    });

    test('is a secret, also the one from before the start', () async {
      final ctx = newContext(own: 'old-token');
      await ctx.sut.renew(name: 'Den');
      await ctx.sut.end();

      expect(ctx.secrets, ['old-token', 'cast-token-1']);
    });

    test('is still the last one after a restart', () => expect(newContext(own: 'old-token').sut.token, 'old-token'));
  });

  group('end', () {
    test('ends only the one of the device', () async {
      final ctx = newContext(own: 'old-token');

      await ctx.sut.end();

      expect((ctx.ended, ctx.kept, ctx.sut.token), ('old-token', null, 't1'));
    });

    test('never ends that of the person', () async {
      final ctx = newContext();

      await ctx.sut.end();

      expect(ctx.server.requests, isEmpty);
    });

    test('is done when the server had ended it already', () async {
      final ctx = newContext(own: 'old-token');
      ctx.server.answers['POST /Sessions/Logout'] = 401;

      await ctx.sut.end();

      expect((ctx.kept, ctx.sut.token), (null, 't1'));
    });

    test('keeps it for another time while the server cannot be reached', () async {
      final ctx = newContext(own: 'old-token');
      ctx.server.answers['POST /Sessions/Logout'] = Sequence([_gone, 204]);

      await ctx.sut.end();
      expect(ctx.kept, 'old-token');

      await ctx.sut.end();
      expect((ctx.ended, ctx.kept), ('old-token old-token', null));
    });

    group('after a failure', () {
      Future<_Context> failToRenew(String path, {String? own = 'old-token'}) async {
        final ctx = newContext(own: own)..lose(path);
        await expectLater(ctx.sut.renew(name: 'Den'), throwsA(same(_gone)));
        return ctx;
      }

      for (final path in ['/QuickConnect/Authorize', '/Users/AuthenticateWithQuickConnect']) {
        test('also ends one that the server made when something else answered $path for it', () async {
          final ctx = newContext(own: 'old-token');
          ctx.server.answers['POST $path'] = path.endsWith('Authorize') ? const FormatException('<html>') : '<html>';
          await expectLater(ctx.sut.renew(name: 'Den'), throwsFormatException);
          ctx.answerAgain();

          await ctx.sut.end();

          expect((ctx.ended, ctx.kept), ('cast-token-1', null));
        });

        test('also ends one that the server made when the answer of $path was lost', () async {
          final ctx = await failToRenew(path);
          ctx.answerAgain();

          await ctx.sut.end();

          expect((ctx.ended, ctx.kept, ctx.sut.token), ('cast-token-1', null, 't1'));
        });
      }

      test('ends the last one when the server made none', () async {
        final ctx = await failToRenew('/QuickConnect/Authorize');
        ctx.server.answers['POST /Users/AuthenticateWithQuickConnect'] = 404;

        await ctx.sut.end();

        expect((ctx.ended, ctx.kept), ('old-token', null));
      });

      test('ends nothing when there was none before either', () async {
        final ctx = await failToRenew('/QuickConnect/Authorize', own: null);
        ctx.server.answers['POST /Users/AuthenticateWithQuickConnect'] = 404;

        await ctx.sut.end();
        await ctx.sut.end();

        expect((ctx.ended, ctx.kept), ('', null));
        expect(ctx.server.to('/Users/AuthenticateWithQuickConnect'), hasLength(1));
      });

      test('looks for it another time while the server cannot be reached', () async {
        final ctx = await failToRenew('/Users/AuthenticateWithQuickConnect');

        await ctx.sut.end();
        expect((ctx.ended, ctx.kept), ('', 'old-token'));

        ctx.answerAgain();
        await ctx.sut.end();
        expect((ctx.ended, ctx.kept), ('cast-token-1', null));
      });

      test('ends only the one that was made after it', () async {
        final ctx = await failToRenew('/QuickConnect/Authorize');
        ctx.answerAgain();
        await ctx.sut.renew(name: 'Den');

        await ctx.sut.end();
        await ctx.sut.end();

        expect((ctx.ended, ctx.kept), ('cast-token-2', null));
      });
    });

    test('also ends one that was still being made', () async {
      final ctx = newContext();
      final allowed = ctx.server.answers['POST /QuickConnect/Authorize'] = Completer<Object?>();
      final made = ctx.sut.renew(name: 'Den');

      final ended = ctx.sut.end();
      allowed.complete(true);

      expect(await made, 'cast-token-1');
      await ended;
      expect((ctx.ended, ctx.kept), ('cast-token-1', null));
    });

    test('still knows it when all of the person is gone from here', () async {
      final ctx = newContext(own: 'old-token');
      final sut = ctx.sut;
      await ctx.store.removeAll('${ctx.account.id}/');

      await sut.end();

      expect(ctx.ended, 'old-token');
    });
  });
}
