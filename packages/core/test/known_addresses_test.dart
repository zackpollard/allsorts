import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'fake_time.dart';

final _home = Uri.parse('http://10.0.0.2:8096');
final _outside = Uri.parse('https://films.example.org/media');
final _other = Uri.parse('https://other.example.org');

/// Where a server answers, and how long that takes. Anywhere else nothing comes back for a long time.
class _Server {
  _Server(this.delays);

  final Map<Uri, Duration> delays;
  final failures = <Uri, ServerUnreachable>{};
  final checks = <Uri>[];

  /// What was asked where, in order.
  final asked = <Uri>[];

  Future<ServerUnreachable?> check(Uri address) async {
    checks.add(address);
    if (failures[address] case final failure?) {
      return failure;
    }

    final delay = delays[address];
    await Future<void>.delayed(delay ?? connectAttemptTimeout);
    return delay == null ? const ServerUnreachable('silent') : null;
  }

  /// A question, which fails the way a connection does.
  Future<Uri> ask(Uri address) async {
    asked.add(address);
    if (failures[address] case final failure?) {
      throw failure;
    }

    await Future<void>.delayed(delays[address] ?? const Duration(seconds: 8));
    return delays.containsKey(address) ? address : throw const ServerUnreachable('no answer', wasHeard: false);
  }

  void goAwayFrom(Uri address, {bool isRefused = true}) {
    delays.remove(address);
    if (isRefused) {
      failures[address] = const ServerUnreachable('refused', wasHeard: false);
    }
  }

  void comeBackTo(Uri address) {
    failures.remove(address);
    delays[address] = _near;
  }
}

const _near = Duration(milliseconds: 10);
const _far = Duration(milliseconds: 100);

void main() {
  late FakeTime time;
  late _Server server;
  setUp(() => time = FakeTime());

  KnownAddresses newSut(List<Uri> addresses, Map<Uri, Duration> delays) {
    server = _Server({...delays});
    return KnownAddresses(addresses, check: server.check);
  }

  /// What came of a question, and when.
  Future<(Object?, Duration)> outcome(Future<Object?> question) async {
    Object? result;
    final startedAt = time.now();
    late Duration took;
    unawaited(
      question.then<void>((value) => result = value, onError: (Object error) => result = error).whenComplete(() {
        took = time.now().difference(startedAt);
      }),
    );
    while (result == null) {
      await time.pass(_near);
    }
    return (result, took);
  }

  Future<Uri> ask(KnownAddresses sut, {bool isRepeatable = true}) =>
      sut.reach(() => server.ask(sut.address), isRepeatable: isRepeatable);

  test(
    'a server with one address is asked there and nowhere else',
    () => time.run(() async {
      final sut = newSut([_home], {});

      sut.lookAround();
      await sut.confirm();
      final (error, _) = await outcome(ask(sut));

      expect(error, isA<ServerUnreachable>());
      expect(await sut.find(), _home);
      expect(server.asked, [_home]);
      expect(server.checks, isEmpty);
    }),
  );

  group('the first question', () {
    test(
      'waits until the server has said that it is there',
      () => time.run(() async {
        final sut = newSut([_home, _outside], {_home: _near});
        final answer = outcome(ask(sut));

        await time.settle();
        expect(server.asked, isEmpty);

        expect(await answer, (_home, _near * 2));
        expect(server.asked, [_home]);
      }),
    );

    test(
      'goes home when both answer, although the last one was outside',
      () => time.run(() async {
        final sut = newSut([_outside, _home], {_outside: _near, _home: _far});

        expect(await outcome(ask(sut)), (_home, _far * 2));
        expect(sut.all.value, [_home, _outside]);
        expect(server.asked, [_home]);
      }),
    );

    test(
      'does not wait long for home when it is far away',
      () => time.run(() async {
        final sut = newSut([_home, _outside], {_outside: _far});

        expect(await outcome(ask(sut)), (_outside, _far * 2 + betterAddressHeadStart));
        expect(server.asked, [_outside]);
      }),
    );

    test(
      'waits for a slow line from outside',
      () => time.run(() async {
        final sut = newSut([_outside, _home], {_outside: const Duration(seconds: 5)});

        expect((await outcome(ask(sut))).$1, _outside);
      }),
    );

    test(
      'fails soon when the server is gone, and the next finds it once it is back',
      () => time.run(() async {
        final sut = newSut([_home, _outside], {});
        server.goAwayFrom(_home);

        final (error, took) = await outcome(ask(sut));
        expect(error, isA<ServerUnreachable>());
        expect(took, otherAddressLimit);
        expect(server.asked, isEmpty);

        // The other one is still being waited for.
        server.comeBackTo(_home);
        expect(await outcome(ask(sut)), (_home, _near * 2));
        expect(server.checks, [_home, _outside, _home]);
      }),
    );

    test(
      'says so when the reason is a certificate',
      () => time.run(() async {
        final sut = newSut([_home, _outside], {});
        server
          ..goAwayFrom(_home)
          ..failures[_outside] = const CertificateNotTrusted('');

        expect((await outcome(ask(sut))).$1, isA<CertificateNotTrusted>());
      }),
    );
  });

  group('when the address in use stops answering', () {
    Future<KnownAddresses> newSettled() async {
      final sut = newSut([_home, _outside], {_home: _near, _outside: _far});
      await outcome(ask(sut));
      await time.pass(_far);
      server.asked.clear();
      server.checks.clear();
      return sut;
    }

    test(
      'a question goes on at the other one, without a word',
      () => time.run(() async {
        final sut = await newSettled();
        server.goAwayFrom(_home);

        expect(await outcome(ask(sut)), (_outside, _far * 2));
        expect(sut.all.value, [_outside, _home]);
      }),
    );

    test(
      'one that gets no answer does not wait until it fails',
      () => time.run(() async {
        final sut = await newSettled();
        server.goAwayFrom(_home, isRefused: false);

        final (answer, took) = await outcome(ask(sut));

        expect((answer, took), (_outside, addressDoubtDelay + sureAddressHeadStart + _far * 2));
      }),
    );

    test(
      'one that the server takes long over goes on as well when the address falls silent meanwhile',
      () => time.run(() async {
        final sut = await newSettled();
        final silentAt = addressDoubtDelay * 2.5;
        unawaited(Future.delayed(silentAt, () => server.goAwayFrom(_home, isRefused: false)));

        final (answer, took) = await outcome(
          sut.reach(() async {
            if (sut.address != _home) {
              return server.ask(sut.address);
            }

            await Future<void>.delayed(const Duration(seconds: 20));
            throw const ServerUnreachable('no answer', wasHeard: false);
          }),
        );

        expect(answer, _outside);
        expect(took, lessThan(silentAt + addressDoubtDelay + sureAddressHeadStart + _far * 2));
      }),
    );

    for (final (wasHeard, asked) in [(true, 1), (false, 2)]) {
      test(
        'what must not happen twice is asked ${asked == 1 ? 'once' : 'again'} when it was '
        '${wasHeard ? 'heard' : 'not heard'}',
        () => time.run(() async {
          final sut = await newSettled();
          server.failures[_home] = ServerUnreachable('', wasHeard: wasHeard);

          final (answer, _) = await outcome(ask(sut, isRepeatable: false));

          expect(answer, wasHeard ? isA<ServerUnreachable>() : _outside);
          expect(server.asked, hasLength(asked));
          expect(sut.address, _outside);
        }),
      );
    }

    test(
      'several questions share one look at each address',
      () => time.run(() async {
        final sut = await newSettled();
        server.goAwayFrom(_home, isRefused: false);

        final answers = await Future.wait([for (var i = 0; i < 5; i++) outcome(ask(sut))]);

        expect(answers.map((answer) => answer.$1).toSet(), {_outside});
        expect(server.checks, [_home, _outside]);
      }),
    );

    test(
      'the loss of the whole server is noticed as soon as with one address',
      () => time.run(() async {
        final sut = await newSettled();
        server.delays.clear();
        final (error, took) = await outcome(ask(sut));

        final single = newSut([_home], {});
        final (_, alone) = await outcome(ask(single));

        expect(error, isA<ServerUnreachable>());
        expect(took, alone);
      }),
    );

    test(
      'a refusal is not taken for silence',
      () => time.run(() async {
        final sut = await newSettled();

        await expectLater(sut.reach(() => throw const RequestRejected(403, '/')), throwsA(isA<RequestRejected>()));

        expect(sut.address, _home);
        expect(server.checks, isEmpty);
      }),
    );

    test(
      'one question that failed on the way changes nothing',
      () => time.run(() async {
        final sut = await newSettled();

        final (error, _) = await outcome(sut.reach(() => throw const ServerUnreachable('')));

        expect(error, isA<ServerUnreachable>());
        expect(sut.address, _home);
      }),
    );

    test(
      'a server that is only busy is not left',
      () => time.run(() async {
        final sut = await newSettled();
        server.delays[_home] = sureAddressHeadStart - _near;

        final answer = outcome(sut.reach(() => Future.delayed(addressDoubtDelay * 3, () => 'late')));

        expect((await answer).$1, 'late');
        expect(sut.address, _home);
      }),
    );

    test(
      'what broke off is not asked for before the server is found',
      () => time.run(() async {
        final sut = await newSettled();
        server.goAwayFrom(_home);

        await outcome(sut.confirm().then((_) => true));

        expect(sut.address, _outside);
      }),
    );
  });

  test(
    'someone outside goes home when they come back, and not before',
    () => time.run(() async {
      final sut = newSut([_outside, _home], {_outside: _far});
      await outcome(ask(sut));

      server.comeBackTo(_home);
      await outcome(sut.confirm().then((_) => true));
      await outcome(sut.reach(() => Future.delayed(addressDoubtDelay * 2, () => '')));
      expect(sut.address, _outside);

      sut.lookAround();
      expect((await outcome(ask(sut))).$1, _home);
    }),
  );

  group('fetch', () {
    test(
      'finds what was put together for another address',
      () => time.run(() async {
        final sut = newSut([_home, _outside], {_outside: _near});
        final seen = <String>[];
        Future<void> fetch(String uri) => sut.fetch(Uri.parse(uri), (uri) async => seen.add('$uri'));

        await outcome(fetch('$_home/Items/1/Images/Primary?tag=a').then((_) => true));
        await outcome(fetch('$_outside/Items/2').then((_) => true));

        expect(seen, ['$_outside/Items/1/Images/Primary?tag=a', '$_outside/Items/2']);
      }),
    );

    test(
      'leaves alone what is somewhere else',
      () => time.run(() async {
        final sut = newSut([_outside, _home], {});
        final seen = <Uri>[];
        final others = [Uri.parse('http://10.0.0.2:5055/a.jpg'), Uri.parse('https://image.example.net/a.jpg'), Uri()];

        for (final uri in others) {
          await sut.fetch(uri, (uri) async => seen.add(uri));
        }

        expect(seen, others);
        expect(server.checks, isEmpty);
      }),
    );
  });

  group('the list', () {
    test('holds one for each host, the secure one if there is a choice', () {
      final open = _outside.replace(scheme: 'http');

      expect(newSut([open, _home, _outside], {}).all.value, [_outside, _home]);
      expect(newSut([_outside, open], {}).all.value, [_outside]);
    });

    test('takes one more, in the place of what was there for its host', () {
      final sut = newSut([_home], {});

      sut
        ..add(_outside)
        ..add(_outside)
        ..add(_home.replace(port: 80));

      expect(sut.all.value, [_home.replace(port: 80), _outside]);
      expect(sut.onHostOf(_outside.replace(path: '')), _outside);
      expect(sut.onHostOf(_other), isNull);
    });

    test('keeps the last one', () {
      final sut = newSut([_home, _outside], {});

      sut
        ..remove(_home)
        ..remove(_outside);

      expect(sut.all.value, [_outside]);
    });

    test(
      'goes on elsewhere when the one in use is taken away',
      () => time.run(() async {
        final sut = newSut([_home, _outside], {_home: _near, _outside: _near, _other: _far})..add(_other);
        await outcome(ask(sut));

        sut.remove(_home);

        expect((await outcome(ask(sut))).$1, _outside);
      }),
    );

    test(
      'does not go back to one that was taken away while it was looked for',
      () => time.run(() async {
        final sut = newSut([_outside, _other, _home], {_home: _far});
        final answer = outcome(ask(sut));
        await time.settle();
        sut.remove(_home);

        expect((await answer).$1, isA<ServerUnreachable>());
        expect(sut.all.value, [_outside, _other]);
      }),
    );

    for (final (name, to, left) in [
      ('home', Uri.parse('http://10.0.0.7:8096'), [Uri.parse('http://10.0.0.7:8096'), _outside]),
      ('outside', _other, [_other, _home, _outside]),
    ]) {
      test('drops only what cannot be right any more when the server moved $name', () {
        final sut = newSut([_home, _outside], {})..moveTo(to);

        expect(sut.all.value, left);
      });
    }
  });

  for (final (address, isHome) in [
    ('http://nas:8096', true),
    ('http://nas.local', true),
    ('https://nas.home.arpa', true),
    ('http://192.168.1.4', true),
    ('http://172.20.0.4', true),
    ('http://172.40.0.4', false),
    ('http://[fd00::1]:8096', true),
    ('http://[2001:db8::1]:8096', false),
    ('https://films.example.org', false),
    ('https://10.example.org', false),
  ]) {
    test('$address is ${isHome ? 'at home' : 'outside'}', () => expect(isHomeAddress(Uri.parse(address)), isHome));
  }
}
