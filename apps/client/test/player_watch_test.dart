import 'dart:async';

import 'package:client/constants.dart';
import 'package:client/platform/shared/playlist_relay.dart';
import 'package:client/platform/tizen/player_watch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> log;
  late Completer<Duration> answer;

  PlayerWatch newSut(WidgetTester tester, {bool isThorough = false}) {
    log = [];
    answer = Completer();
    const files = {
      '/proc/meminfo': 'MemFree: 5 kB\nMemAvailable:  212000 kB\n',
      '/proc/self/status': 'VmRSS:\t 180000 kB\nVmSwap:\t 40 kB\n',
      '/proc/loadavg': '3.21 2 1 1/300 1\n',
    };
    return PlayerWatch(
      log: log.add,
      relay: LoopbackRelay(),
      countEvents: () => 7,
      isThorough: isThorough,
      read: (path) async => files[path]!,
      now: tester.binding.clock.now,
    );
  }

  testWidgets('says nothing of a call that is soon over', (tester) async {
    final sut = newSut(tester);

    unawaited(sut.follow('getPosition', answer.future));
    answer.complete(slowCall);
    await tester.pump(longCall * 2);

    expect(log, isEmpty);
  });

  testWidgets('says how long a slow call took', (tester) async {
    final sut = newSut(tester);

    unawaited(sut.follow('getPosition', answer.future));
    answer.complete(const Duration(milliseconds: 300));
    await tester.pump();

    expect(log, ['The player took 300 ms over getPosition']);
  });

  testWidgets('says that a player had to be made on the thread that draws, however quick that was', (tester) async {
    final sut = newSut(tester);

    unawaited(sut.follow('create on the thread that draws', answer.future));
    answer.complete(const Duration(milliseconds: 20));
    await tester.pump();

    expect(log, ['The player took 20 ms over create on the thread that draws']);
  });

  testWidgets('says what else goes on while a call takes longer than a second, less and less often', (tester) async {
    final sut = newSut(tester);

    unawaited(sut.follow('dispose', answer.future));
    await tester.pump(longCall ~/ 2);
    final other = Completer<Duration>();
    unawaited(sut.follow('create', other.future));
    await tester.pump(longCall ~/ 2);

    expect(log.single, startsWith('The player still works on dispose, at '));
    expect(
      log.single,
      endsWith(
        'Open: dispose for 1.0 s, create for 0.5 s. The app answers: nothing. Free: 212000 kB, taken: 180000 kB, '
        'swapped: 40 kB. Busy: 3.21. Events: 7',
      ),
    );
    log.clear();
    for (var second = 1; second < 9; second++) {
      await tester.pump(longCall);
    }
    expect(log.where((line) => line.startsWith('The player still works on dispose')), hasLength(3));
    answer.complete(const Duration(seconds: 9));
    await tester.pump();
    expect(log.last, 'The player took 9000 ms over dispose');
    other.complete(slowCall);
    await tester.pump();
  });

  test(
    'a thorough one also says what was quick, what the app gave the player, and that a thread stood still',
    () async {
      final log = <String>[];
      final relay = LoopbackRelay();
      final sut = PlayerWatch(log: log.add, relay: relay, countEvents: () => 0, isThorough: true);

      await sut.follow('prepare', Future.value(const Duration(milliseconds: 20)));
      await sut.follow('getPosition', Future.value(const Duration(milliseconds: 20)));
      relay.onAnswered!(RelayAnswer('piece', Completer()));
      await Future<void>.delayed(pulse * 2);
      final watch = Stopwatch()..start();
      while (watch.elapsed < longPulse * 2) {}
      await Future<void>.delayed(pulse);

      expect(log.where((line) => line.startsWith('The player')), [
        startsWith('The player is done with prepare after 20 ms, at '),
      ]);
      expect(log, contains(startsWith('The app gave the player piece for ')));
      expect(log, contains(startsWith('The app stood still for ')));
      sut.rest();
    },
  );
}
