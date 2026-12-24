@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:client/platform/shared/lan_cast_search.dart';
import 'package:core/core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pretended_cast.dart';

void main() {
  const pause = Duration(milliseconds: 60);

  late int port;
  late NetworkInterface loopback;
  late List<OwnAddress> own;

  /// How often a search has looked for networks, as it does before each question.
  late int rounds;
  setUp(() async {
    rounds = 0;
    final free = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    port = free.port;
    free.close();
    loopback = (await LanCastSearch.findLoopback()).first.network;
    own = [(network: loopback, address: InternetAddress('127.0.0.1'))];
  });

  /// All addresses that begin with 127 lead back here, so each can stand for a network.
  OwnAddress newAddress(String address) => (network: loopback, address: InternetAddress(address));

  Future<List<OwnAddress>> findOwn() async {
    rounds++;
    return own;
  }

  LanCastSearch newSearch() => LanCastSearch(findOwn: findOwn, port: port, pauses: const [pause]);

  Future<PretendedCast> moveIn(PretendedCast cast, {String home = '127.0.77.1'}) async {
    await cast.moveIn(port, home: home);
    return cast;
  }

  /// What a search says, until the test is over.
  StreamIterator<List<CastNeighbour>> look([LanCastSearch? search]) {
    final lists = StreamIterator((search ?? newSearch()).search());
    addTearDown(lists.cancel);
    return lists;
  }

  /// Lets lists go by until one is as [expected].
  Future<void> waitFor(
    StreamIterator<List<CastNeighbour>> lists,
    String Function(CastNeighbour) read,
    List<String> expected,
  ) async {
    var last = <String>[];
    do {
      await lists.moveNext().timeout(const Duration(seconds: 5), onTimeout: () => fail('$last stays'));
      last = [...lists.current.map(read)];
    } while (!listEquals(last, expected));
  }

  String nameOf(CastNeighbour neighbour) => neighbour.name;

  test('says at once that it looks, and then who is there', () async {
    await moveIn(PretendedCast('one', name: 'Living room'));
    final lists = look();

    await lists.moveNext();
    expect(lists.current, isEmpty);

    await lists.moveNext();
    expect(lists.current, [
      (id: 'one', name: 'Living room', model: 'Chromecast', address: '127.0.77.1', port: 8009, hasPicture: true),
    ]);
  });

  test('asks nobody before somebody listens, and nobody after that', () async {
    final cast = await moveIn(PretendedCast('one'));
    final search = newSearch().search();
    await Future<void>.delayed(pause * 3);
    expect(cast.questions, isEmpty);

    await search.firstWhere((there) => there.isNotEmpty);
    final before = rounds;
    await Future<void>.delayed(pause ~/ 2);
    final asked = cast.questions.length;
    await Future<void>.delayed(pause * 5);

    expect((rounds, cast.questions.length), (before, asked));
  });

  test('stops as well before it has begun', () async {
    final cast = await moveIn(PretendedCast('one'));
    for (final delay in [Duration.zero, const Duration(milliseconds: 1), const Duration(milliseconds: 3)]) {
      final search = newSearch().search().listen((_) {});
      await Future<void>.delayed(delay);
      await search.cancel();
    }
    await Future<void>.delayed(pause);
    final asked = cast.questions.length;
    await Future<void>.delayed(pause * 5);

    expect(cast.questions.length, asked);
  });

  test('two can look at the same time, and each stops by itself', () async {
    await moveIn(PretendedCast('one'));
    final first = look(), second = look();
    await waitFor(first, nameOf, ['one']);
    await waitFor(second, nameOf, ['one']);

    await first.cancel();
    await moveIn(PretendedCast('two'));

    await waitFor(second, nameOf, ['one', 'two']);
  });

  test('asks again, because questions get lost', () async {
    await moveIn(PretendedCast('one')..misses = 4);

    await waitFor(look(), nameOf, ['one']);
  });

  test('somebody who comes later goes to the end', () async {
    await moveIn(PretendedCast('b'));
    final lists = look();
    await waitFor(lists, nameOf, ['b']);

    await moveIn(PretendedCast('a'));

    await waitFor(lists, nameOf, ['b', 'a']);
  });

  test('hears at once who says goodbye', () async {
    final cast = await moveIn(PretendedCast('one'));
    final lists = look(LanCastSearch(findOwn: findOwn, port: port));
    await waitFor(lists, nameOf, ['one']);
    await moveIn(PretendedCast('two'));
    await waitFor(lists, nameOf, ['one', 'two']);

    final watch = Stopwatch()..start();
    cast
      ..say(cast.goodbye)
      ..leave();
    await waitFor(lists, nameOf, ['two']);

    expect(watch.elapsed, lessThan(const Duration(milliseconds: 900)));
  });

  test('misses who leaves without a word', () async {
    final cast = await moveIn(PretendedCast('one'));
    final lists = look();
    await waitFor(lists, nameOf, ['one']);
    await moveIn(PretendedCast('two'));
    await waitFor(lists, nameOf, ['one', 'two']);

    cast.leave();

    await waitFor(lists, nameOf, ['two']);
  });

  test('follows one that gets another address', () async {
    final cast = await moveIn(PretendedCast('one'));
    final lists = look();
    await waitFor(lists, (neighbour) => neighbour.address, ['127.0.77.1']);

    cast.leave();
    await moveIn(PretendedCast('one', at: ['127.0.77.5']), home: '127.0.77.5');

    await waitFor(lists, (neighbour) => neighbour.address, ['127.0.77.5']);
  });

  test('has one address for a device that is in the network twice', () async {
    final cable = await moveIn(PretendedCast('one'));
    await moveIn(PretendedCast('one', at: ['127.0.77.2']), home: '127.0.77.2');
    final heard = <List<CastNeighbour>>[];
    final listening = newSearch().search().listen(heard.add);
    addTearDown(listening.cancel);

    await Future.doWhile(() async {
      await Future<void>.delayed(pause);
      return cable.questions.length < 20;
    });

    expect(heard, hasLength(2));
    expect(heard, [isEmpty, hasLength(1)]);
  });

  for (final (name, reachesOne, reachesAll) in [
    ('behind a firewall that lets through only what is said to everybody', false, true),
    ('on a Wi-Fi that loses what is said to everybody', true, false),
  ]) {
    test('finds a device $name', () async {
      await moveIn(
        PretendedCast('one')
          ..reachesOne = reachesOne
          ..reachesAll = reachesAll,
      );

      await waitFor(look(), nameOf, ['one']);
    });
  }

  test('asks in every network, also in one that comes later', () async {
    final cast = await moveIn(PretendedCast('one'));
    own = [newAddress('127.0.0.1'), newAddress('127.0.88.1')];
    final lists = look();
    await waitFor(lists, nameOf, ['one']);
    own = [...own, newAddress('127.0.99.1')];
    await Future<void>.delayed(pause * 4);

    expect(cast.questions.map((question) => question.address.address).toSet(), {
      '127.0.0.1',
      '127.0.88.1',
      '127.0.99.1',
    });
  });

  test('has nobody without a network, and everybody again with the next one', () async {
    await moveIn(PretendedCast('one'));
    final home = own;
    own = [];
    final lists = look();
    await lists.moveNext();
    expect(lists.current, isEmpty);

    own = home;
    await waitFor(lists, nameOf, ['one']);
    own = [];
    final before = rounds;
    await waitFor(lists, nameOf, []);
    expect(rounds - before, lessThan(4), reason: 'nobody waits as long as for one that says nothing');
    own = home;
    await waitFor(lists, nameOf, ['one']);
  });

  test('gets over a system that cannot say which networks there are', () async {
    await moveIn(PretendedCast('one'));
    final sut = LanCastSearch(
      findOwn: () => rounds++ == 0 ? throw const SocketException('') : findOwn(),
      port: port,
      pauses: const [pause],
    );

    await waitFor(look(sut), nameOf, ['one']);
  });

  test('gets over an address that is gone by the time it is used', () async {
    await moveIn(PretendedCast('one'));
    own = [newAddress('198.51.100.9'), ...own];

    await waitFor(look(), nameOf, ['one']);
  });

  test('gets over noise', () async {
    final cast = await moveIn(PretendedCast('one'));
    final lists = look();
    await waitFor(lists, nameOf, ['one']);

    cast
      ..say(Uint8List(0))
      ..say(Uint8List.fromList([1, 2, 3]))
      ..say(Uint8List.sublistView(cast.notice, 0, 80))
      ..say(Uint8List(9000)..[2] = 0x84);
    await moveIn(PretendedCast('two'));

    await waitFor(lists, nameOf, ['one', 'two']);
  });
}
