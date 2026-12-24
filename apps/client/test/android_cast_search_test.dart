import 'dart:async';
import 'dart:io';

import 'package:client/platform/android/android_cast_search.dart';
import 'package:core/core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = EventChannel('client/cast_search');

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  /// What Android was asked for, and the way back.
  late List<String> asked;
  late MockStreamHandlerEventSink android;
  late AndroidCastSearch sut;

  setUp(() {
    asked = [];
    sut = AndroidCastSearch();
    messenger.setMockStreamHandler(
      _channel,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          asked.add('look');
          android = sink;
        },
        onCancel: (_) => asked.add('stop'),
      ),
    );
  });
  tearDown(() => messenger.setMockStreamHandler(_channel, null));

  Map<String, Object?> newService(String id, {List<String> at = const ['192.168.1.20'], Map<String, String>? texts}) =>
      {
        'addresses': at,
        'port': 8009,
        'texts': texts ?? {'id': id, 'fn': id, 'md': 'Chromecast', 'ca': '4101'},
      };

  /// Listens, and gives what is heard.
  Future<List<List<CastNeighbour>>> listen({void Function(StreamSubscription<Object?>)? onStart}) async {
    final heard = <List<CastNeighbour>>[];
    final listening = sut.search().listen(heard.add);
    onStart == null ? addTearDown(listening.cancel) : onStart(listening);
    await pumpEventQueue();
    return heard;
  }

  Future<void> say(List<Map<String, Object?>> services) {
    android.success(services);
    return pumpEventQueue();
  }

  Iterable<String> names(List<CastNeighbour> there) => there.map((neighbour) => neighbour.id);

  test('says that the search has begun, and then who is there', () async {
    final heard = await listen();
    expect(heard, isEmpty);

    await say([]);
    await say([newService('one')]);

    expect(heard, [
      isEmpty,
      [(id: 'one', name: 'one', model: 'Chromecast', address: '192.168.1.20', port: 8009, hasPicture: true)],
    ]);
  });

  test('is quiet when nothing is new', () async {
    final heard = await listen();
    await say([]);
    await say([]);
    await say([newService('one')]);
    await say([newService('one'), newService('', texts: {})]);

    expect(heard, hasLength(2));
  });

  test('reads what is said in whichever letters it has its names', () async {
    final heard = await listen();
    await say([
      newService('', texts: {'ID': 'one', 'Fn': 'Kitchen', 'MD': 'Speaker', 'cA': '4'}),
    ]);

    expect(heard.single.single, (
      id: 'one',
      name: 'Kitchen',
      model: 'Speaker',
      address: '192.168.1.20',
      port: 8009,
      hasPicture: false,
    ));
  });

  for (final (addresses, chosen) in [
    (['fe80::1', 'fd00::20', '192.168.1.20'], '192.168.1.20'),
    (['fe80::1', 'fd00::20'], 'fd00::20'),
    (['fe80::1'], null),
    (['127.0.0.1', '0.0.0.0', '255.255.255.255', '224.0.0.251', '::1', '::', 'ff02::fb', 'fd00::20'], 'fd00::20'),
    (['127.0.0.1'], null),
    (['nonsense'], null),
    (<String>[], null),
  ]) {
    test('chooses $chosen of $addresses', () async {
      final heard = await listen();
      await say([newService('one', at: addresses)]);

      expect(heard.single.map((neighbour) => neighbour.address), [?chosen]);
    });
  }

  test('keeps in the address through which network it leads', () async {
    final network = (await NetworkInterface.list(includeLoopback: true)).first;
    final heard = await listen();
    await say([
      newService('one', at: ['fe80::1%${network.name}']),
    ]);

    expect(heard.single.single.address, 'fe80::1%${network.name}');
  });

  test('has Android look once for everybody, and only while somebody listens', () async {
    late StreamSubscription<Object?> first, second;
    sut.search();
    await pumpEventQueue();
    expect(asked, isEmpty);

    await listen(onStart: (listening) => first = listening);
    await say([newService('one')]);
    final late = await listen(onStart: (listening) => second = listening);
    expect(late.map(names), [
      ['one'],
    ]);

    await first.cancel();
    await say([newService('two')]);
    expect(late.map(names).last, ['two']);
    expect(asked, ['look']);

    await second.cancel();
    expect(asked, ['look', 'stop']);
  });

  test('begins anew the next time', () async {
    late StreamSubscription<Object?> first;
    await listen(onStart: (listening) => first = listening);
    await say([newService('one')]);
    await first.cancel();

    final heard = await listen();
    expect(heard, isEmpty);

    await say([]);
    expect(heard, [isEmpty]);
    expect(asked, ['look', 'stop', 'look']);
  });

  test('CastSearch.kt has the names that are read here', () {
    String read(String file) => File(file).readAsStringSync();
    final host = read('android/app/src/main/kotlin/io/github/zackpollard/allsorts/CastSearch.kt');
    final names = RegExp(r"service\['(\w+)'\]").allMatches(read('lib/platform/android/android_cast_search.dart'));

    expect(host, contains('EventChannel(messenger, "${_channel.name}")'));
    expect(
      {for (final name in names) name[1]},
      {for (final name in RegExp(r'"(\w+)" to it\.').allMatches(host)) name[1]},
    );
  });
}
