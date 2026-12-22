import 'dart:async';

import 'package:core/core.dart';
import 'package:jellyfin_api/jellyfin_api.dart';
import 'package:test/test.dart';

import 'live_tv_context.dart';

void main() {
  late List<String?> found;

  /// Channels are named by their numbers.
  Future<ChannelDial> typing(List<String> numbers, String text, {Object? answer}) async {
    final ctx = LiveTvContext(
      answers: {
        'GET /LiveTv/Channels':
            answer ??
            {
              'Items': [
                for (final (index, number) in numbers.indexed)
                  {'Id': 'c$index', 'Name': number, 'ChannelNumber': number, 'Type': 'TvChannel'},
              ],
            },
      },
    );
    final sut = ChannelDial(liveTv: ctx.liveTv, logger: ctx.logger);
    found = [];
    unawaited(sut.open(text[0]).then((channel) => found.add(channel?.name)));
    text.substring(1).split('').forEach(sut.type);
    await pumpEventQueue();
    return sut;
  }

  group('goes at once', () {
    for (final (name, numbers, text, expected) in [
      ('when no longer number can follow', ['5', '51', '7'], '51', '51'),
      ('with leading zeros', ['5', '7'], '005', '5'),
      ('when the channel has leading zeros', ['0042', '7'], '42', '0042'),
      ('to a number with a dot', ['10', '10.2'], '10-2', '10.2'),
      ('to a number with a dash typed without one', ['10-1', '10-2'], '102', '10-2'),
      ('to a number with words after it', ['7 HD', '8'], '7', '7 HD'),
    ]) {
      test(name, () async {
        await typing(numbers, text);

        expect(found, [expected]);
      });
    }
  });

  test('waits for more while a longer number can follow', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final sut = await typing(['5', '51'], '5');
      expect(found, isEmpty);
      expect(sut.state.value!.channel!.name, '5');

      await timers.elapse(dialPause);

      expect(found, ['5']);
      expect((sut.isOpen, sut.state.value), (false, null));
    });
  });

  test('waits for the end of a number that starts with a dash more', () async {
    final sut = await typing(['10', '10-2'], '10-');

    expect(sut.state.value!.channel, isNull);
    expect(found, isEmpty);
    sut.type('2');
    await pumpEventQueue();

    expect(found, ['10-2']);
  });

  test('goes when confirmed', () async {
    final sut = await typing(['5', '51'], '5');

    sut.confirm();
    await pumpEventQueue();

    expect(found, ['5']);
  });

  test('offers a choice when several channels fit, with the exact one first', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final sut = await typing(['10-2', '102', '7'], '102');
      expect(sut.state.value!.matches!.map((channel) => channel.name), ['102', '10-2']);

      sut.move(1);
      await timers.elapse(dialPause);

      expect(found, ['10-2']);
    });
  });

  test('says when there is no such channel, and lets someone start over', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final sut = await typing(['5', '7'], '9');
      expect(sut.state.value!.isUnknown, isTrue);
      expect(found, isEmpty);

      sut.type('7');
      await pumpEventQueue();

      expect(found, ['7']);
    });
  });

  test('puts a wrong number away after a while', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      await typing(['5', '7'], '9');

      await timers.elapse(dialPause);

      expect(found, [null]);
    });
  });

  group('erase', () {
    test('takes back the last digit', () async {
      final sut = await typing(['5', '51', '517'], '51');

      sut.erase();

      expect((sut.state.value!.text, sut.state.value!.channel?.name), ('5', '5'));
      expect(found, isEmpty);
    });

    for (final (name, text) in [('the only digit is taken back', '5'), ('the number was wrong', '98')]) {
      test('starts over when $name', () async {
        final timers = HeldTimers();
        await timers.run(() async {
          final sut = await typing(['5', '51'], text);

          sut.erase();
          await pumpEventQueue();

          expect((sut.isOpen, sut.state.value), (false, null));
          expect(found, [null]);
        });
      });
    }
  });

  test('stops when cancelled', () async {
    final timers = HeldTimers();
    await timers.run(() async {
      final sut = await typing(['5', '51'], '5');

      sut.cancel();
      await timers.elapse(dialPause);

      expect(found, [null]);
    });
  });

  test('remembers what was confirmed until the channels are known', () async {
    final answer = Completer<Object?>();
    final sut = await typing(const [], '5', answer: answer);
    sut.confirm();
    expect((sut.state.value!.text, sut.state.value!.matches), ('5', null));

    answer.complete({
      'Items': [newChannel(5), newChannel(51)],
    });
    await pumpEventQueue();

    expect(found, ['Channel 5']);
  });

  test('gives up when the channels cannot be loaded', () async {
    final sut = await typing(const [], '5', answer: const ServerUnreachable('down'));

    expect(found, [null]);
    expect(sut.isOpen, isFalse);
  });
}
